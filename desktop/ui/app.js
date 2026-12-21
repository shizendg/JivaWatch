// 主窗口与托盘浮层：订阅外壳每秒推送的 snapshot 事件并渲染，按告警设置给读数着色。
"use strict";

const isPopover = new URLSearchParams(location.search).get("view") === "popover";
const t = (key, vars) => JW.t(key, vars);
let decimal = new Intl.NumberFormat(JW.language, { minimumFractionDigits: 1, maximumFractionDigits: 1 });
const THERMAL_ORDER = ["nominal", "fair", "serious", "critical"];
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
  decimal = new Intl.NumberFormat(JW.language, { minimumFractionDigits: 1, maximumFractionDigits: 1 });
  document.title = t("appName");
  JW.translate();
  if (!latest) $("network-chart").setAttribute("aria-label", t("chartLabel", { state: t("netWarmup") }));
}

// 告警关闭或缺样本时恢复常规颜色；返回本次是否超限，让磁盘详情与颜色共用同一判定。
function markAlert(metric, reached) {
  const alert = JW.prefs?.alerts[metric];
  const card = document.querySelector(`[data-alert="${metric}"]`);
  const value = card.querySelector(".metric-value");
  if (alert?.enabled && reached(alert)) {
    value.dataset.loadHigh = "";
    card.style.setProperty("--load-color", alert.color);
    return true;
  }
  delete value.dataset.loadHigh;
  return false;
}

// 与 Mac 版相同的固定量纲；null 贯穿到界面，断网和缺样本不会显示为 0。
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
  $("network-chart").setAttribute("aria-label", t("chartLabel", { state: state.textContent }));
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
  if (JW.isLinux) {
    // 纵轴只在上限标单位，中点沿用同一量纲。例如上限为 1 MB/s 时，中点为 0.5。
    const top = ceiling / (ceiling >= MEGABYTE ? MEGABYTE : ceiling >= KILOBYTE ? KILOBYTE : 1);
    $("chart-max").textContent = `${top} ${maxUnit}`;
    $("chart-middle").textContent = top % 2 ? decimal.format(top / 2) : top / 2;
  } else {
    $("chart-max").textContent = `${max} ${maxUnit}`;
    $("chart-middle").textContent = formatSpeed(ceiling / 2).join(" ");
  }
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
  const diskPercent = snapshot.diskAvailable != null && snapshot.diskTotal
    ? Math.round(Math.max(0, snapshot.diskTotal - snapshot.diskAvailable) / snapshot.diskTotal * 100) : null;
  const isDiskHigh = markAlert("disk", alert => diskPercent != null && diskPercent >= alert.threshold);
  if (diskPercent != null) {
    $("disk-value").textContent = `${decimal.format(snapshot.diskAvailable / GIGABYTE)} ${t("unitGB")}`;
    const total = `${decimal.format(snapshot.diskTotal / GIGABYTE)} ${t("unitGB")}`;
    $("disk-detail").textContent = JW.isLinux && isDiskHigh
      ? t("diskFreeUsed", { used: `${diskPercent}%`, total })
      : t("diskFree", { total });
  } else if (JW.isLinux) {
    $("disk-value").textContent = $("disk-detail").textContent = "—";
  }

  const thermal = snapshot.thermal;
  const [valueKey, detailKey] = thermal.state === "level" ? THERMAL_KEYS[thermal.level]
    : thermal.state === "unavailable" ? ["thermalUnavailable", "thermalUnavailableDetail"]
    : [null, "thermalDetailPending"];
  $("thermal-value").textContent = valueKey ? t(valueKey) : "—";
  $("thermal-detail").textContent = t(detailKey);

  const status = t(snapshot.networkState === "sampling" && snapshot.cpu == null ? "sampleBaseline" : "sampleEverySecond");
  for (const node of document.querySelectorAll(".sample-status")) node.textContent = status;

  const memoryPercent = snapshot.memoryUsed != null && snapshot.memoryTotal ? snapshot.memoryUsed / snapshot.memoryTotal * 100 : null;
  markAlert("cpu", alert => cpu != null && Math.round(cpu) >= alert.threshold);
  markAlert("memory", alert => memoryPercent != null && Math.round(memoryPercent) >= alert.threshold);
  markAlert("thermal", alert => thermal.state === "level" && THERMAL_ORDER.indexOf(thermal.level) >= THERMAL_ORDER.indexOf(alert.level));
}

if (isPopover) {
  document.body.classList.add("popover");
  // Esc 收起浮层，与 Mac 菜单栏浮层一致；失焦和再次点击托盘图标由外壳处理。
  document.addEventListener("keydown", event => event.key === "Escape" && JW.invoke("close_popover"));
}
for (const button of document.querySelectorAll(".open-settings")) {
  button.addEventListener("click", () => JW.invoke("open_settings"));
}
JW.onPrefs(() => {
  applyLanguage();
  if (latest) render(latest);
});
applyLanguage();
new ResizeObserver(() => latest && render(latest)).observe($("network-chart"));
JW.start().then(() => {
  JW.listen("snapshot", event => render(event.payload));
  return JW.invoke("latest_snapshot");
}).then(snapshot => snapshot && render(snapshot));
