// 主窗口：订阅外壳每秒推送的 snapshot 事件并渲染。偏好、告警与设置窗口见需求目录 02 的 2.5～2.7。
"use strict";

const tauri = window.__TAURI__;
const language = resolveNovaLanguage(navigator.languages?.[0] ?? navigator.language);
const t = (key, vars) => novaText(language, key, vars);
const decimal = new Intl.NumberFormat(language, { minimumFractionDigits: 1, maximumFractionDigits: 1 });
const KILOBYTE = 1000;
const MEGABYTE = 1000 * 1000;
const GIGABYTE = 1000 * 1000 * 1000;
const GIBIBYTE = 1024 ** 3;
const THERMAL_KEYS = {
  nominal: ["thermalNominal", "thermalDetailNominal"],
  fair: ["thermalFair", "thermalDetailFair"],
  serious: ["thermalSerious", "thermalDetailSerious"],
  critical: ["thermalCritical", "thermalDetailCritical"]
};
const NETWORK_KEYS = { connected: "netOnline", sampling: "netWarmup", offline: "netOffline", unavailable: "netUnavailable" };
const $ = id => document.getElementById(id);
let latest = null;

function applyLanguage() {
  document.documentElement.lang = language;
  document.title = t("appName");
  for (const node of document.querySelectorAll("[data-i18n]")) node.textContent = t(node.dataset.i18n);
  for (const node of document.querySelectorAll("[data-i18n-title]")) node.title = t(node.dataset.i18nTitle);
}

// 与原型相同的固定量纲；null 贯穿到界面，断网和缺样本不会显示为 0。
function formatSpeed(bytes) {
  if (bytes == null) return ["—", ""];
  if (bytes >= MEGABYTE - KILOBYTE / 2) return [decimal.format(bytes / MEGABYTE), t("unitMB")];
  if (bytes >= KILOBYTE) return [Math.round(bytes / KILOBYTE).toString(), t("unitKB")];
  return [Math.round(bytes).toString(), t("unitB")];
}

// 纵轴上限取 1、2、5 × 10ⁿ 中不小于峰值的最小值，空闲时为 2 B/s，与 Mac 版一致。
function chartCeiling(history) {
  const peak = Math.max(0, ...history.flatMap(point => [point.upload ?? 0, point.download ?? 0]));
  let step = 1;
  while (true) {
    for (const factor of [1, 2, 5]) if (factor * step >= Math.max(peak, 2)) return factor * step;
    step *= 10;
  }
}

function drawChart(history, now, ceiling) {
  const chart = $("network-chart");
  const context = chart.getContext("2d");
  const width = chart.clientWidth;
  const height = chart.clientHeight;
  if (!context || !width) return;
  const ratio = window.devicePixelRatio || 1;
  chart.width = Math.round(width * ratio);
  chart.height = Math.round(height * ratio);
  context.setTransform(ratio, 0, 0, ratio, 0, 0);
  const palette = getComputedStyle(chart);
  context.strokeStyle = palette.getPropertyValue("--grid").trim();
  context.lineWidth = 1;
  context.beginPath();
  for (const row of [1, height / 2, height - 1]) {
    context.moveTo(0, row);
    context.lineTo(width, row);
  }
  context.stroke();

  // 横轴按实际时间放置，断档与睡眠留白。
  for (const [metric, token] of [["upload", "--up"], ["download", "--download"]]) {
    context.strokeStyle = palette.getPropertyValue(token).trim();
    context.lineWidth = 1.5;
    context.lineJoin = "round";
    context.lineCap = "round";
    context.beginPath();
    let connected = false;
    for (const point of history) {
      const speed = point[metric];
      if (speed == null) {
        connected = false;
        continue;
      }
      const x = 1 + (1 - (now - point.time) / 60) * (width - 2);
      const y = height - 1 - Math.min(speed / ceiling, 1) * (height - 2);
      if (connected) context.lineTo(x, y);
      else context.moveTo(x, y);
      connected = true;
    }
    context.stroke();
  }
}

function render(snapshot) {
  latest = snapshot;
  const state = $("network-state");
  state.dataset.state = snapshot.networkState;
  state.textContent = t(NETWORK_KEYS[snapshot.networkState]);
  const [up, upUnit] = formatSpeed(snapshot.upload);
  const [down, downUnit] = formatSpeed(snapshot.download);
  $("network-up").textContent = up;
  $("network-up-unit").textContent = upUnit;
  $("network-down").textContent = down;
  $("network-down-unit").textContent = downUnit;

  const history = snapshot.history;
  const now = history.at(-1)?.time ?? 0;
  const ceiling = chartCeiling(history);
  const [max, maxUnit] = formatSpeed(ceiling);
  $("chart-max").textContent = `${max} ${maxUnit}`;
  $("chart-middle").textContent = formatSpeed(ceiling / 2).join(" ");
  drawChart(history, now, ceiling);

  const cpu = snapshot.cpu == null ? null : Math.round(snapshot.cpu);
  $("cpu-value").textContent = cpu == null ? "—" : `${cpu}%`;
  $("cpu-meter").style.inlineSize = `${cpu ?? 0}%`;

  if (snapshot.memoryUsed != null && snapshot.memoryTotal) {
    $("memory-value").textContent = `${Math.round(snapshot.memoryUsed / snapshot.memoryTotal * 100)}%`;
    $("memory-detail").textContent = t("memoryUsed", {
      used: decimal.format(snapshot.memoryUsed / GIBIBYTE),
      total: `${Math.round(snapshot.memoryTotal / GIBIBYTE)} ${t("unitGiB")}`
    });
  }
  if (snapshot.diskAvailable != null && snapshot.diskTotal) {
    $("disk-value").textContent = `${decimal.format(snapshot.diskAvailable / GIGABYTE)} ${t("unitGB")}`;
    $("disk-detail").textContent = t("diskFree", { total: `${decimal.format(snapshot.diskTotal / GIGABYTE)} ${t("unitGB")}` });
  }

  const thermal = snapshot.thermal;
  const [valueKey, detailKey] = thermal.state === "level" ? THERMAL_KEYS[thermal.level]
    : thermal.state === "unavailable" ? ["thermalUnavailable", "thermalUnavailableDetail"]
    : [null, "thermalDetailPending"];
  $("thermal-value").textContent = valueKey ? t(valueKey) : "—";
  $("thermal-detail").textContent = t(detailKey);

  $("sample-status").textContent = t(snapshot.networkState === "sampling" && snapshot.cpu == null ? "sampleBaseline" : "sampleEverySecond");
}

applyLanguage();
$("open-settings").addEventListener("click", () => tauri.core.invoke("open_settings"));
new ResizeObserver(() => latest && render(latest)).observe($("network-chart"));
tauri.event.listen("snapshot", event => render(event.payload));
tauri.core.invoke("latest_snapshot").then(snapshot => snapshot && render(snapshot));
