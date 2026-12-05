// Replays recordings made by `thrumline record` (see data.js). No diffing happens here.
"use strict";
const data = window.THRUMLINE;
const $ = (id) => document.getElementById(id);

// ---------- Myers edit graph ----------
const canvas = $("graph");
const ctx = canvas.getContext("2d");
let trace = null;

function setTrace(name) {
  trace = data.trace[name];
  const slider = $("step");
  slider.max = String(trace.steps.length - 1);
  slider.value = "0";
  drawGraph();
}

function drawGraph() {
  const d = Number($("step").value);
  $("step-out").textContent = String(d);
  const n = trace.a.length, m = trace.b.length;
  const size = canvas.width;
  const margin = 44;
  const cell = Math.min((size - margin - 12) / Math.max(n, 1), (size - margin - 12) / Math.max(m, 1));
  const X = (x) => margin + x * cell, Y = (y) => margin + y * cell;
  ctx.clearRect(0, 0, size, size);
  ctx.fillStyle = "#fff";
  ctx.fillRect(0, 0, size, size);
  // labels
  ctx.fillStyle = "#5c5b56";
  ctx.font = `${Math.max(9, Math.min(14, cell * 0.45))}px Menlo, monospace`;
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  const short = (s) => (s.length > 3 ? s.trim().slice(0, 3) : s);
  for (let x = 0; x < n; x++) ctx.fillText(short(trace.a[x]), X(x + 0.5), margin / 2);
  for (let y = 0; y < m; y++) ctx.fillText(short(trace.b[y]), margin / 2, Y(y + 0.5));
  // grid
  ctx.strokeStyle = "#e3e0d8";
  ctx.lineWidth = 1;
  ctx.beginPath();
  for (let x = 0; x <= n; x++) { ctx.moveTo(X(x), Y(0)); ctx.lineTo(X(x), Y(m)); }
  for (let y = 0; y <= m; y++) { ctx.moveTo(X(0), Y(y)); ctx.lineTo(X(n), Y(y)); }
  ctx.stroke();
  // diagonals for equal lines
  ctx.strokeStyle = "#b9b4a6";
  ctx.beginPath();
  for (let x = 0; x < n; x++) for (let y = 0; y < m; y++) {
    if (trace.a[x] === trace.b[y]) { ctx.moveTo(X(x), Y(y)); ctx.lineTo(X(x + 1), Y(y + 1)); }
  }
  ctx.stroke();
  // moves of every step up to d
  for (let s = 0; s <= d; s++) {
    const recent = s === d;
    ctx.strokeStyle = recent ? "#2a5db0" : "rgba(42,93,176,0.35)";
    ctx.lineWidth = recent ? 2.5 : 1.5;
    for (const [from, mid, to] of trace.steps[s].moves) {
      ctx.beginPath();
      ctx.moveTo(X(from[0]), Y(from[1]));
      ctx.lineTo(X(mid[0]), Y(mid[1]));
      ctx.lineTo(X(to[0]), Y(to[1]));
      ctx.stroke();
    }
  }
  // frontier dots
  ctx.fillStyle = "#c2410c";
  for (const [k, x] of trace.steps[d].frontier) {
    const y = x - k;
    if (x < 0 || y < 0 || x > n || y > m) continue;
    ctx.beginPath();
    ctx.arc(X(x), Y(y), Math.max(3, cell * 0.12), 0, Math.PI * 2);
    ctx.fill();
  }
  // final path once the search is done
  if (d === trace.steps.length - 1) {
    ctx.strokeStyle = "#11632b";
    ctx.lineWidth = 4;
    ctx.beginPath();
    trace.path.forEach(([x, y], i) => (i ? ctx.lineTo(X(x), Y(y)) : ctx.moveTo(X(x), Y(y))));
    ctx.stroke();
  }
  const list = $("frontier");
  list.textContent = "";
  for (let s = 0; s <= d; s++) {
    const li = document.createElement("li");
    li.textContent = `d=${s}: ` + trace.steps[s].frontier.map(([k, x]) => `k${k}→(${x},${x - k})`).join("  ");
    list.appendChild(li);
  }
  if (d === trace.steps.length - 1) {
    const li = document.createElement("li");
    li.textContent = `reached (${n},${m}) with ${trace.distance} edits: the green path`;
    list.appendChild(li);
  }
}

// ---------- algorithm comparison ----------
function lineSpan(text, cls) {
  const s = document.createElement("span");
  s.textContent = text === "" ? " " : text;
  if (cls) s.className = cls;
  return s;
}

function renderCompare(name) {
  const c = data.compare[name];
  const box = $("algos");
  box.textContent = "";
  for (const alg of ["myers", "patience", "histogram"]) {
    const r = c.algorithms[alg];
    const fig = document.createElement("figure");
    const cap = document.createElement("figcaption");
    const removed = r.changes.reduce((t, ch) => t + ch[1], 0), added = r.changes.reduce((t, ch) => t + ch[3], 0);
    cap.textContent = `${alg}: −${removed} +${added}`;
    const pre = document.createElement("pre");
    pre.setAttribute("aria-label", `${alg} diff`);
    for (const line of r.unified.replace(/\n$/, "").split("\n")) {
      const cls = line.startsWith("@@") ? "hunk" : line.startsWith("+") ? "add" : line.startsWith("-") ? "del" : "";
      pre.appendChild(lineSpan(line, cls));
    }
    fig.append(cap, pre);
    box.appendChild(fig);
  }
}

// ---------- merge ----------
function fill(pre, lines) {
  pre.textContent = "";
  for (const l of lines) pre.appendChild(lineSpan(l, ""));
}

function renderMerge() {
  const mg = data.merge.config;
  const style = $("merge-style").value;
  fill($("m-mine"), mg.mine);
  fill($("m-base"), mg.base);
  fill($("m-theirs"), mg.theirs);
  const r = mg.styles[style];
  $("merge-count").textContent = `${r.conflicts} conflict${r.conflicts === 1 ? "" : "s"}`;
  const pre = $("m-result");
  pre.textContent = "";
  let inside = false;
  for (const line of r.text.replace(/\n$/, "").split("\n")) {
    const isMarker = /^(<{7}|={7}|\|{7}|>{7})( |$)/.test(line);
    if (line.startsWith("<<<<<<<")) inside = true;
    pre.appendChild(lineSpan(line, isMarker ? "marker" : inside ? "conflict" : ""));
    if (line.startsWith(">>>>>>>")) inside = false;
  }
}

$("trace-sample").addEventListener("change", (e) => setTrace(e.target.value));
$("step").addEventListener("input", drawGraph);
$("compare-sample").addEventListener("change", (e) => renderCompare(e.target.value));
$("merge-style").addEventListener("change", renderMerge);
setTrace("paper");
$("step").value = $("step").max;
drawGraph();
renderCompare("functions");
renderMerge();
