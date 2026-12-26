// The phone at the top is really plugged into the window below: its cable of light goes from one to the other, and can be pulled.
findLatest("JuanraZ89/mtpformac");

const stage = document.querySelector(".stage"), phone = document.querySelector(".phone"), screenshot = document.querySelector(".stage > .window");
const canvas = document.querySelector(".cable"), state = document.querySelector(".state"), bar = document.querySelector(".bar i"), button = document.querySelector(".pull");
stars(document.querySelector(".sky"), 230);

const copy = { part: 0.34, isCut: false, news: null, newsEnds: 0, rest: 0 };
let pulled = 0, alarm = 0, travelled = 0, speed = 0;

function describe() {
  const number = Math.floor(copy.part * 100), percent = say(`${number}%`, `${number} %`);
  if (copy.isCut) return say(`Cut short at ${percent}`, `Cortada en el ${percent}`);
  if (copy.news) return copy.news();
  if (copy.part >= 1) return say("842 MB copied", "842 MB copiados");
  return say(`Copying Camera, ${percent}`, `Copiando Cámara, ${percent}`);
}

let shown = "";
function show() {
  const text = describe();
  if (text !== shown) state.textContent = shown = text;
  bar.style.width = `${Math.min(copy.part, 1) * 100}%`;
  button.textContent = copy.isCut ? say("Plug it back in", "Vuelve a enchufarlo") : say("Pull the cable", "Suelta el cable");
}

const particles = (() => {
  const noise = steady(77);
  return Array.from({ length: 130 }, () => ({ start: noise(), haste: 0.7 + noise() * 0.7, weight: noise(), lane: noise() * 2 - 1 }));
})();

/** The line in the middle of the bundle, and how far from it each strand goes. Its ends are tied and the middle opens like an aurora. */
function course(points, width, time) {
  const [a, b, c, d] = points;
  return (lane, part) => {
    const rest = 1 - part;
    const at = (axis) => rest ** 3 * a[axis] + 3 * rest * rest * part * b[axis] + 3 * rest * part * part * c[axis] + part ** 3 * d[axis];
    const slope = (axis) => 3 * rest * rest * (b[axis] - a[axis]) + 6 * rest * part * (c[axis] - b[axis]) + 3 * part * part * (d[axis] - c[axis]);
    const acrossX = -slope(1), acrossY = slope(0), length = Math.max(Math.hypot(acrossX, acrossY), 0.001);
    const open = Math.max(0, Math.sin(part * Math.PI)) ** 1.25;
    const fold = lane + 0.34 * Math.sin(lane * 3.1 + part * 4.2 + time * 0.34) + 0.13 * Math.sin(lane * 7 - part * 6 + time * 0.5);
    const away = fold * open * width + lane * 1.7;
    return [at(0) + (acrossX / length) * away, at(1) + (acrossY / length) * away];
  };
}

function plug(context, [x, y], angle, size, color) {
  context.save();
  context.translate(x, y);
  context.rotate(angle);
  context.shadowColor = paint(color, 0.9);
  context.shadowBlur = 22;
  const metal = (from, to, bright, dark) => {
    const shade = context.createLinearGradient(from, 0, to, 0);
    shade.addColorStop(0, `hsl(220 6% ${dark}%)`); shade.addColorStop(0.5, `hsl(220 10% ${bright}%)`); shade.addColorStop(1, `hsl(220 6% ${dark * 0.8}%)`);
    return shade;
  };
  context.fillStyle = metal(-size * 0.33, size * 0.33, 92, 48);
  context.beginPath(); context.roundRect(-size * 0.33, -size * 1.65, size * 0.66, size * 0.8, size * 0.14); context.fill();
  context.fillStyle = metal(-size / 2, size / 2, 98, 62);
  context.beginPath(); context.roundRect(-size / 2, -size, size, size * 1.15, size * 0.2); context.fill();
  context.restore();
}

function draw(time, step) {
  const ease = step ? Math.min(1, step * 6) : isStill.matches ? 1 : 0;
  pulled += ((copy.isCut ? 1 : 0) - pulled) * ease;
  alarm += ((copy.isCut ? 1 : 0) - alarm) * ease;
  speed += ((copy.isCut || copy.part >= 1 ? 0 : 1) - speed) * ease;
  travelled += speed * step * 0.27;
  if (!copy.isCut && step) {
    if (copy.part < 1) copy.part += step / 46; else if ((copy.rest += step) > 4) Object.assign(copy, { part: 0, rest: 0 });
    if (copy.news && time > copy.newsEnds) copy.news = null;
  }
  show();

  const { context } = fit(canvas), box = stage.getBoundingClientRect(), device = phone.getBoundingClientRect(), target = screenshot.getBoundingClientRect();
  const lean = (24 * Math.PI) / 180, down = [-Math.sin(lean), Math.cos(lean)], height = phone.clientHeight || parseFloat(getComputedStyle(phone).height), size = Math.max(17, height * 0.062);
  const middle = [device.left + device.width / 2 - box.left, device.top + device.height / 2 - box.top];
  const away = height / 2 + size * 1.25 + pulled * height * 0.17, sway = pulled * Math.sin(time * 1.3) * 7;
  const head = [middle[0] + down[0] * away + sway, middle[1] + down[1] * away + pulled * 14];
  const port = [head[0] + down[0] * size * 0.1, head[1] + down[1] * size * 0.1];
  const narrow = innerWidth <= 820, end = [target.left - box.left + target.width * (narrow ? 0.3 : 0.47), target.top - box.top - size * 0.9];
  const reach = Math.hypot(end[0] - port[0], end[1] - port[1]);
  const points = [port, [port[0] + down[0] * reach * 0.62, port[1] + down[1] * reach * 0.62], [end[0] - reach * 0.1, end[1] - reach * 0.78], end];
  const place = course(points, Math.min(120, reach * 0.27), time), steps = 44;

  const glow = mix(night.glow, night.danger, alarm), counter = mix(night.counter, night.danger, alarm), shade = context.createLinearGradient(...port, ...end), strength = 1 - alarm * 0.45;
  for (const [where, color, opacity] of [[0, night.ice, 1], [0.14, glow, 1], [0.5, glow, 0.85], [0.82, counter, 0.8], [1, night.blush, 1]]) shade.addColorStop(where, paint(color, opacity));

  context.fillStyle = shade;
  context.globalAlpha = 0.055 * strength;
  for (let band = 0; band < 7; band++) {
    const left = -1 + band * 0.24;
    context.beginPath();
    for (let index = 0; index <= steps; index++) context.lineTo(...place(left, index / steps));
    for (let index = steps; index >= 0; index--) context.lineTo(...place(left + 0.62, index / steps));
    context.fill();
  }

  const strands = new Path2D();
  for (let strand = 0; strand < 34; strand++) {
    const lane = (strand / 33) * 2 - 1;
    strands.moveTo(...place(lane, 0));
    for (let index = 1; index <= steps; index++) strands.lineTo(...place(lane, index / steps));
  }
  context.strokeStyle = shade;
  for (const [width, opacity] of [[6, 0.045], [2.8, 0.11], [0.9, 0.62]]) {
    context.lineWidth = width;
    context.globalAlpha = opacity * strength;
    context.stroke(strands);
  }

  context.lineCap = "round";
  for (const { start, haste, weight, lane } of particles) {
    const way = (start + travelled * haste) % 1, fade = Math.min(1, way * 7) * Math.min(1, (1 - way) * 7) * speed;
    if (fade < 0.02) continue;
    const front = place(lane, way), back = place(lane, Math.max(0, way - 0.035)), dot = 0.9 + weight * 1.7;
    context.globalAlpha = fade * 0.9;
    context.strokeStyle = paint(night.glow, 0.55);
    context.lineWidth = dot * 1.3;
    context.beginPath(); context.moveTo(...back); context.lineTo(...front); context.stroke();
    context.fillStyle = paint(night.glow, 0.28);
    context.beginPath(); context.arc(...front, dot * 2.6, 0, 7); context.fill();
    context.fillStyle = paint(night.ice);
    context.beginPath(); context.arc(...front, dot, 0, 7); context.fill();
  }
  context.globalAlpha = 1;
  plug(context, head, lean, size, glow);
  plug(context, end, Math.PI, size, glow);
}

const refresh = animate(stage, draw);
button.addEventListener("click", () => {
  copy.isCut = !copy.isCut;
  if (!copy.isCut) {
    const number = Math.floor(copy.part * 100);
    copy.news = () => say(`Going on from ${number}%`, `Sigue desde el ${number} %`);
    copy.newsEnds = Infinity;
    setTimeout(() => { copy.news = null; show(); }, 2600);
  }
  show();
  refresh();
});
addEventListener("languagechange", show);
document.querySelector(".demo").hidden = false;
show();
