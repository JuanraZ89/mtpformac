#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// An MTP-capable USB interface that is plugged in right now. Reading this does not open the device.
@interface USBInterfaceInfo : NSObject
@property (nonatomic, readonly) uint64_t registryID;
@property (nonatomic, readonly) uint16_t vendorID;
@property (nonatomic, readonly) uint16_t productID;
@property (nonatomic, readonly, copy) NSString *vendorName;
@property (nonatomic, readonly, copy) NSString *productName;
@property (nonatomic, readonly, copy) NSString *serialNumber;
/// Link speed in Mbit/s, 0 when unknown.
@property (nonatomic, readonly) uint32_t linkSpeed;
/// The process that has the interface open, if any.
@property (nonatomic, readonly, copy, nullable) NSString *ownerName;
@property (nonatomic, readonly) int ownerPID;
@end

typedef void (^USBCompletion)(NSError *_Nullable error, NSUInteger count);

/// One open MTP interface: a bulk pipe each way, plus the interrupt pipe that carries events.
@interface USBChannel : NSObject
+ (NSArray<USBInterfaceInfo *> *)connectedInterfaces;
/// Calls `handler` on the main queue whenever a USB interface appears or goes away.
+ (void)startMonitoring:(dispatch_block_t)handler;

- (nullable instancetype)initWithRegistryID:(uint64_t)registryID error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSUInteger maxPacketSize;

/// A buffer the controller can use without copying. Its length is fixed.
- (nullable NSMutableData *)transferBufferWithCapacity:(NSUInteger)capacity;
/// nil sends a zero-length packet.
- (void)writeData:(nullable NSMutableData *)data completion:(USBCompletion)completion;
- (void)readIntoData:(NSMutableData *)data completion:(USBCompletion)completion;
/// Class request on the interface. For a device-to-host request `data` receives the reply. Returns the byte count or -1.
- (NSInteger)sendClassRequest:(uint8_t)request toHost:(BOOL)toHost data:(nullable NSMutableData *)data;
- (void)readEventsWithHandler:(void (^)(NSData *event))handler;
- (void)abortTransfers;
- (void)clearStalls;
- (void)close;
@end

NS_ASSUME_NONNULL_END
