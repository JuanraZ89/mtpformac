// What every page of the apps needs: two languages, the newest version, and drawings that rest when nobody looks.
const isStill = matchMedia("(prefers-reduced-motion: reduce)");
const say = (english, spanish) => (document.documentElement.lang === "es" ? spanish : english);

function speak(language) {
  const page = document.documentElement;
  page.lang = language;
  document.title = page.dataset[language + "Title"];
  for (const button of document.querySelectorAll(".languages button")) button.setAttribute("aria-pressed", button.value === language);
  for (const element of document.querySelectorAll("[data-label-en]")) element.setAttribute("aria-label", element.dataset[language === "es" ? "labelEs" : "labelEn"]);
  dispatchEvent(new Event("languagechange"));
}

for (const button of document.querySelectorAll(".languages button")) button.addEventListener("click", () => {
  try { localStorage.setItem("language", button.value); } catch {}
  speak(button.value);
});
addEventListener("DOMContentLoaded", () => speak(document.documentElement.lang));

// Without an answer the links still lead to the page of the latest version.
async function findLatest(repository) {
  try {
    const release = await (await fetch(`https://api.github.com/repos/${repository}/releases/latest`)).json();
    const file = release.assets.find((asset) => asset.name.endsWith(".zip"));
    for (const link of document.querySelectorAll("a.button")) link.href = file.browser_download_url;
    const show = () => {
      const size = (file.size / 1e6).toLocaleString(document.documentElement.lang, { maximumFractionDigits: 1 });
      for (const place of document.querySelectorAll(".version")) place.textContent = `${release.tag_name.slice(1)}, ${size} MB. `;
    };
    addEventListener("languagechange", show);
    show();
  } catch {}
}

/** The same noise every time. */
function steady(seed) {
  return () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let mixed = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    mixed = (mixed + Math.imul(mixed ^ (mixed >>> 7), 61 | mixed)) ^ mixed;
    return ((mixed ^ (mixed >>> 14)) >>> 0) / 4294967296;
  };
}

/** Fits a canvas to its box and gives back its context, measured in points. */
function fit(canvas) {
  const scale = Math.min(devicePixelRatio || 1, 2), { clientWidth: width, clientHeight: height } = canvas;
  if (canvas.width !== Math.round(width * scale) || canvas.height !== Math.round(height * scale)) {
    canvas.width = Math.round(width * scale);
    canvas.height = Math.round(height * scale);
  }
  const context = canvas.getContext("2d");
  context.setTransform(scale, 0, 0, scale, 0, 0);
  context.clearRect(0, 0, width, height);
  return { context, width, height };
}

/** Calls `draw(seconds, step)` thirty times a second while `element` can be seen. Whoever asked for less motion gets a picture. */
function animate(element, draw) {
  let isSeen = false, isRunning = false, last = 0, time = 4;
  const frame = (now) => {
    isRunning = isSeen && !document.hidden && !isStill.matches;
    if (!isRunning) { last = 0; return; }
    requestAnimationFrame(frame);
    if (last && now - last < 30) return;
    const step = last ? Math.min((now - last) / 1000, 0.1) : 0;
    last = now;
    time += step;
    draw(time, step);
  };
  const wake = () => {
    if (isStill.matches) draw(time, 0);
    else if (!isRunning) { isRunning = true; requestAnimationFrame(frame); }
  };
  new IntersectionObserver(([entry]) => { isSeen = entry.isIntersecting; wake(); }).observe(element);
  document.addEventListener("visibilitychange", wake);
  isStill.addEventListener("change", wake);
  new ResizeObserver(() => draw(time, 0)).observe(element);
  return () => { if (isStill.matches) draw(time, 1); };
}

/** Points of light that stay where they are. */
function stars(canvas, count) {
  const draw = () => {
    const { context, width, height } = fit(canvas), noise = steady(41);
    for (let index = 0; index < count; index++) {
      const x = noise() * width, y = noise() * height, depth = noise() ** 3, side = 0.7 + depth * 1.4;
      context.fillStyle = `rgb(255 255 255 / ${0.12 + depth * 0.5})`;
      context.beginPath();
      context.arc(x, y, side / 2 + 0.2, 0, 7);
      context.fill();
    }
  };
  new ResizeObserver(draw).observe(canvas);
}

const mix = (from, to, part) => from.map((value, index) => Math.round(value + (to[index] - value) * part));
const paint = (color, opacity = 1) => `rgb(${color[0]} ${color[1]} ${color[2]} / ${Math.max(0, opacity).toFixed(3)})`;
const night = { glow: [62, 139, 255], counter: [224, 82, 126], ice: [199, 227, 255], blush: [255, 204, 224], danger: [255, 126, 130] };
