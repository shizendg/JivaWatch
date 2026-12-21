// 设置窗口：四个分类的控件读写同一份偏好，改动由外壳保存并即时同步到主窗口、浮层和托盘。
"use strict";

const $ = id => document.getElementById(id);
const tabs = [...document.querySelectorAll('[role="tab"]')];
const PERCENT_METRICS = ["cpu", "memory", "disk"];

function selectTab(tab, focus = false) {
  for (const other of tabs) {
    const selected = other === tab;
    other.setAttribute("aria-selected", String(selected));
    other.tabIndex = selected ? 0 : -1;
    $(other.getAttribute("aria-controls")).hidden = !selected;
  }
  if (JW.isLinux) document.querySelector(".settings-panels").scrollTop = 0;
  if (focus) tab.focus();
}

function fillLanguages() {
  const select = $("language");
  if (select.options.length) return;
  for (const [code, name] of NOVA_LANGUAGES) select.add(new Option(name, code));
}

// 偏好变化（含其他窗口触发的变化）后整体回填，正在输入的阈值框除外。
function render(prefs) {
  document.title = JW.t("settingsTitle");
  JW.translate();
  $("language").value = JW.language;
  for (const radio of document.querySelectorAll('[name="appearance"]')) radio.checked = radio.value === prefs.appearance;
  $("tray-visible").checked = prefs.trayVisible;
  // 托盘关闭时各项开关保留状态但不可改，与 Mac 版菜单栏设置一致。
  for (const toggle of document.querySelectorAll("[data-tray-item]")) {
    toggle.checked = prefs.trayItems[toggle.dataset.trayItem];
    toggle.disabled = !prefs.trayVisible;
  }
  for (const row of document.querySelectorAll(".load-row")) {
    const metric = row.dataset.metric;
    const alert = prefs.alerts[metric];
    const threshold = row.querySelector('[name="threshold"]');
    const level = row.querySelector('[name="level"]');
    if (threshold && document.activeElement !== threshold) {
      threshold.value = alert.threshold;
      threshold.removeAttribute("aria-invalid");
      row.querySelector(".load-error").hidden = true;
    }
    if (level) level.value = alert.level;
    row.querySelector('[name="color"]').value = alert.color;
    row.querySelector('[name="enabled"]').checked = alert.enabled;
    // 与 Mac 版一致：开关关闭时阈值和颜色保留但不可编辑。
    for (const control of row.querySelectorAll('[name="threshold"], [name="level"], [name="color"]')) control.disabled = !alert.enabled;
  }
}

// 登录自启以系统记录为准：打开窗口、窗口重新获得焦点和每次改动后都回读。
async function refreshLogin() {
  try {
    $("launch-at-login").checked = await JW.invoke("get_login");
    $("launch-at-login").disabled = false;
  } catch {
    $("launch-at-login").disabled = true;
  }
}

async function changeLogin(enabled) {
  const toggle = $("launch-at-login");
  const error = $("login-error");
  toggle.disabled = true;
  error.hidden = true;
  try {
    toggle.checked = await JW.invoke("set_login", { enabled });
  } catch (reason) {
    error.textContent = JW.t(enabled ? "loginEnableFailed" : "loginDisableFailed", { error: String(reason) });
    error.hidden = false;
    await refreshLogin();
  }
  toggle.disabled = false;
}

function bind() {
  $("launch-at-login").addEventListener("change", event => changeLogin(event.target.checked));
  window.addEventListener("focus", refreshLogin);

  for (const tab of tabs) tab.addEventListener("click", () => selectTab(tab));
  document.querySelector('[role="tablist"]').addEventListener("keydown", event => {
    const step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
    if (!step) return;
    event.preventDefault();
    const index = tabs.findIndex(tab => tab.getAttribute("aria-selected") === "true");
    selectTab(tabs[(index + step + tabs.length) % tabs.length], true);
  });

  $("language").addEventListener("change", event => JW.update(prefs => { prefs.language = event.target.value; }));
  for (const radio of document.querySelectorAll('[name="appearance"]')) {
    radio.addEventListener("change", () => JW.update(prefs => { prefs.appearance = radio.value; }));
  }
  $("tray-visible").addEventListener("change", event => JW.update(prefs => { prefs.trayVisible = event.target.checked; }));
  for (const toggle of document.querySelectorAll("[data-tray-item]")) {
    toggle.addEventListener("change", event => JW.update(prefs => { prefs.trayItems[toggle.dataset.trayItem] = event.target.checked; }));
  }
  const isWindows = /Windows/.test(navigator.userAgent);
  $("tray-windows-hint").hidden = !isWindows;
  // Windows 没有热状态读数，只移除告警控件，保留已存偏好与独立的托盘开关。
  if (isWindows) document.querySelector('.load-row[data-metric="thermal"]').remove();

  for (const row of document.querySelectorAll(".load-row")) {
    const metric = row.dataset.metric;
    row.querySelector('[name="enabled"]').addEventListener("change", event => {
      JW.update(prefs => { prefs.alerts[metric].enabled = event.target.checked; });
    });
    row.querySelector('[name="color"]').addEventListener("change", event => {
      JW.update(prefs => { prefs.alerts[metric].color = event.target.value; });
    });
    row.querySelector('[name="level"]')?.addEventListener("change", event => {
      JW.update(prefs => { prefs.alerts[metric].level = event.target.value; });
    });
    const threshold = row.querySelector('[name="threshold"]');
    if (!threshold) continue;
    // 只接受 1 至 100 的整数；输入无效时提示并保留上一次的有效值。
    threshold.addEventListener("input", () => {
      const value = Number(threshold.value);
      const valid = threshold.value !== "" && Number.isInteger(value) && value >= 1 && value <= 100;
      if (valid) threshold.removeAttribute("aria-invalid");
      else threshold.setAttribute("aria-invalid", "true");
      row.querySelector(".load-error").hidden = valid;
      if (valid) JW.update(prefs => { prefs.alerts[metric].threshold = value; });
    });
    threshold.addEventListener("blur", () => render(JW.prefs));
  }

  for (const button of document.querySelectorAll("[data-community]")) {
    button.addEventListener("click", () => JW.invoke("open_community", { which: button.dataset.community }));
  }
}

fillLanguages();
bind();
selectTab(tabs[0]);
JW.onPrefs(render);
JW.start();
refreshLogin();
window.__TAURI__.app.getVersion().then(version => { $("version").textContent = version; });
