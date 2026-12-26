#import "USBBridge.h"
#import <IOKit/IOKitLib.h>
#import <IOUSBHost/IOUSBHost.h>

@interface USBInterfaceInfo ()
@property (nonatomic, readwrite) uint64_t registryID;
@property (nonatomic, readwrite) uint16_t vendorID;
@property (nonatomic, readwrite) uint16_t productID;
@property (nonatomic, readwrite, copy) NSString *vendorName;
@property (nonatomic, readwrite, copy) NSString *productName;
@property (nonatomic, readwrite, copy) NSString *serialNumber;
@property (nonatomic, readwrite) uint32_t linkSpeed;
@property (nonatomic, readwrite, copy, nullable) NSString *ownerName;
@property (nonatomic, readwrite) int ownerPID;
@end

@implementation USBInterfaceInfo
@end

static id ownProperty(io_service_t service, NSString *key) {
    return CFBridgingRelease(IORegistryEntryCreateCFProperty(service, (__bridge CFStringRef)key, kCFAllocatorDefault, 0));
}

static id inheritedProperty(io_service_t service, NSString *key) {
    return CFBridgingRelease(IORegistryEntrySearchCFProperty(service, kIOServicePlane, (__bridge CFStringRef)key, kCFAllocatorDefault,
                                                             kIORegistryIterateRecursively | kIORegistryIterateParents));
}

static NSString *firstString(io_service_t service, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        id value = inheritedProperty(service, key);
        if ([value isKindOfClass:NSString.class] && [value length] > 0) return value;
    }
    return @"";
}

static unsigned numberOr(id value, unsigned fallback) {
    return [value isKindOfClass:NSNumber.class] ? [value unsignedIntValue] : fallback;
}

/// Still-image class (cameras, consoles), or a vendor interface that calls itself MTP (most Android phones).
static BOOL speaksMTP(io_service_t service) {
    unsigned cls = numberOr(ownProperty(service, @"bInterfaceClass"), 0);
    unsigned sub = numberOr(ownProperty(service, @"bInterfaceSubClass"), 0);
    if (numberOr(inheritedProperty(service, @"idVendor"), 0) == 0x05ac) return NO;   // iPhones go through Photos and Finder
    if (cls == 6 && sub == 1) return YES;
    if (cls != 0xff) return NO;
    for (NSString *key in @[ @"kUSBString", @"USB Interface Name" ]) {
        id name = ownProperty(service, key);
        if ([name isKindOfClass:NSString.class] && [name rangeOfString:@"MTP" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

static NSError *usbError(IOReturn code) {
    return [NSError errorWithDomain:NSMachErrorDomain code:code userInfo:nil];
}

@implementation USBChannel {
    IOUSBHostInterface *_interface;
    IOUSBHostPipe *_in;
    IOUSBHostPipe *_out;
    IOUSBHostPipe *_events;
    dispatch_queue_t _queue;
    BOOL _closed;
}

+ (NSArray<USBInterfaceInfo *> *)connectedInterfaces {
    NSMutableArray *found = [NSMutableArray array];
    io_iterator_t iterator = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"), &iterator) != KERN_SUCCESS) return found;
    io_service_t service;
    while ((service = IOIteratorNext(iterator))) {
        if (speaksMTP(service)) {
            USBInterfaceInfo *info = [USBInterfaceInfo new];
            uint64_t entry = 0;
            IORegistryEntryGetRegistryEntryID(service, &entry);
            info.registryID = entry;
            info.vendorID = numberOr(inheritedProperty(service, @"idVendor"), 0);
            info.productID = numberOr(inheritedProperty(service, @"idProduct"), 0);
            info.vendorName = firstString(service, @[ @"kUSBVendorString", @"USB Vendor Name" ]);
            info.productName = firstString(service, @[ @"kUSBProductString", @"USB Product Name" ]);
            info.serialNumber = firstString(service, @[ @"kUSBSerialNumberString", @"USB Serial Number" ]);
            static const uint32_t speeds[] = { 0, 12, 1, 480, 5000, 10000, 20000 };   // tIOUSBHostConnectionSpeed: none, full, low, high, super...
            unsigned speed = numberOr(inheritedProperty(service, @"USBSpeed"), 0);
            info.linkSpeed = speed < sizeof(speeds) / sizeof(*speeds) ? speeds[speed] : 0;
            id owner = ownProperty(service, @"UsbExclusiveOwner");                     // "pid 812, ptpcamerad"
            if ([owner isKindOfClass:NSString.class]) {
                NSScanner *scanner = [NSScanner scannerWithString:owner];
                int pid = 0;
                [scanner scanString:@"pid" intoString:nil];
                [scanner scanInt:&pid];
                [scanner scanString:@"," intoString:nil];
                info.ownerPID = pid;
                info.ownerName = [[owner substringFromIndex:scanner.scanLocation] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            }
            [found addObject:info];
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(iterator);
    return found;
}

static void interfacesChanged(void *context, io_iterator_t iterator) {
    io_service_t service;
    while ((service = IOIteratorNext(iterator))) IOObjectRelease(service);   // draining re-arms the notification
    ((__bridge dispatch_block_t)context)();
}

+ (void)startMonitoring:(dispatch_block_t)handler {
    static IONotificationPortRef port;
    if (port) return;
    port = IONotificationPortCreate(kIOMainPortDefault);
    IONotificationPortSetDispatchQueue(port, dispatch_get_main_queue());
    void *context = (void *)CFBridgingRetain([handler copy]);   // lives as long as the app
    for (NSString *kind in @[ @kIOMatchedNotification, @kIOTerminatedNotification ]) {
        io_iterator_t iterator = 0;
        if (IOServiceAddMatchingNotification(port, kind.UTF8String, IOServiceMatching("IOUSBHostInterface"), interfacesChanged, context, &iterator) == KERN_SUCCESS)
            interfacesChanged(context, iterator);
    }
}

- (nullable instancetype)initWithRegistryID:(uint64_t)registryID error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _queue = dispatch_queue_create("mtpformac.usb", DISPATCH_QUEUE_SERIAL);
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID));
    if (!service) {
        if (error) *error = usbError(kIOReturnNoDevice);
        return nil;
    }
    _interface = [[IOUSBHostInterface alloc] initWithIOService:service options:IOUSBHostObjectInitOptionsNone queue:_queue error:error interestHandler:nil];
    IOObjectRelease(service);
    if (!_interface) return nil;

    const IOUSBConfigurationDescriptor *configuration = _interface.configurationDescriptor;
    const IOUSBInterfaceDescriptor *descriptor = _interface.interfaceDescriptor;
    const IOUSBDescriptorHeader *current = (const IOUSBDescriptorHeader *)descriptor;
    const IOUSBEndpointDescriptor *endpoint;
    while ((endpoint = IOUSBGetNextEndpointDescriptor(configuration, descriptor, current))) {
        current = (const IOUSBDescriptorHeader *)endpoint;
        unsigned address = endpoint->bEndpointAddress, type = endpoint->bmAttributes & 3;
        BOOL toHost = (address & 0x80) != 0;
        if (type == 2 && toHost && !_in) _in = [_interface copyPipeWithAddress:address error:error];
        if (type == 2 && !toHost && !_out) {
            _out = [_interface copyPipeWithAddress:address error:error];
            _maxPacketSize = OSSwapLittleToHostInt16(endpoint->wMaxPacketSize) & 0x7ff;
        }
        if (type == 3 && toHost && !_events) _events = [_interface copyPipeWithAddress:address error:nil];
    }
    if (!_in || !_out) {
        if (error && !*error) *error = usbError(kIOReturnNoResources);
        [self close];
        return nil;
    }
    return self;
}

- (void)dealloc { [self close]; }

- (nullable NSMutableData *)transferBufferWithCapacity:(NSUInteger)capacity {
    return [_interface ioDataWithCapacity:capacity error:nil];
}

- (void)enqueue:(nullable NSMutableData *)data on:(IOUSBHostPipe *)pipe completion:(USBCompletion)completion {
    NSError *error = nil;
    // The block keeps `data` alive until the controller is done with it.
    BOOL queued = [pipe enqueueIORequestWithData:data completionTimeout:0 error:&error completionHandler:^(IOReturn status, NSUInteger count) {
        (void)data;
        completion(status == kIOReturnSuccess ? nil : usbError(status), count);
    }];
    if (!queued) completion(error ?: usbError(kIOReturnError), 0);
}

- (void)writeData:(nullable NSMutableData *)data completion:(USBCompletion)completion {
    if (_closed) return completion(usbError(kIOReturnNoDevice), 0);
    [self enqueue:data on:_out completion:completion];
}

- (void)readIntoData:(NSMutableData *)data completion:(USBCompletion)completion {
    if (_closed) return completion(usbError(kIOReturnNoDevice), 0);
    [self enqueue:data on:_in completion:completion];
}

- (NSInteger)sendClassRequest:(uint8_t)request toHost:(BOOL)toHost data:(nullable NSMutableData *)data {
    if (_closed) return -1;
    IOUSBDeviceRequest setup = {
        .bmRequestType = (UInt8)((toHost ? 0x80 : 0) | 0x21),   // class request, to the interface
        .bRequest = request,
        .wValue = 0,
        .wIndex = _interface.interfaceDescriptor->bInterfaceNumber,
        .wLength = (UInt16)data.length,
    };
    NSUInteger count = 0;
    return [_interface sendDeviceRequest:setup data:data bytesTransferred:&count completionTimeout:1.0 error:nil] ? (NSInteger)count : -1;
}

- (void)readEventsWithHandler:(void (^)(NSData *))handler {
    if (_closed || !_events) return;
    NSMutableData *buffer = [NSMutableData dataWithLength:64];
    __weak typeof(self) weakSelf = self;
    [self enqueue:buffer on:_events completion:^(NSError *error, NSUInteger count) {
        if (error) return;   // unplugged, closed, or a device that does not send events
        if (count > 0) handler([buffer subdataWithRange:NSMakeRange(0, count)]);
        [weakSelf readEventsWithHandler:handler];
    }];
}

- (void)abortTransfers {
    [_in abortWithOption:IOUSBHostAbortOptionSynchronous error:nil];
    [_out abortWithOption:IOUSBHostAbortOptionSynchronous error:nil];
}

- (void)clearStalls {
    [_in clearStallWithError:nil];
    [_out clearStallWithError:nil];
}

- (void)close {
    if (_closed) return;
    _closed = YES;
    [_interface destroy];
}

@end
