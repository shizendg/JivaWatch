// 三个窗口共用：读取偏好、解析界面语言、应用外观，并在设置改动后即时同步。
"use strict";

const JW = (() => {
  const tauri = window.__TAURI__;
  // 由外壳给无系统装饰的窗口加标记，避免其他平台与浮层显示第二套标题栏。
  const isLinux = new URLSearchParams(location.search).get("platform") === "linux";
  if (isLinux) document.documentElement.dataset.platform = "linux";
  const darkQuery = window.matchMedia("(prefers-color-scheme: dark)");
  const listeners = [];
  let prefs = null;
  let language = resolveNovaLanguage(navigator.languages?.[0] ?? navigator.language);

  // 「自动」跟随系统；样式只认 data-scheme，避免系统与所选外观两套规则互相覆盖。
  function applyScheme() {
    const choice = prefs?.appearance ?? "auto";
    const scheme = choice === "auto" ? (darkQuery.matches ? "dark" : "light") : choice;
    document.documentElement.dataset.scheme = scheme;
  }

  function adopt(next) {
    prefs = next;
    language = next.language ?? resolveNovaLanguage(navigator.languages?.[0] ?? navigator.language);
    document.documentElement.lang = language;
    applyScheme();
    for (const listener of listeners) listener(prefs);
  }

  applyScheme();
  darkQuery.addEventListener("change", applyScheme);

  return {
    isLinux,
    get prefs() { return prefs; },
    get language() { return language; },
    t: (key, vars) => novaText(language, key, vars),
    invoke: (command, args) => tauri.core.invoke(command, args),
    listen: (event, handler) => tauri.event.listen(event, handler),
    onPrefs(listener) { listeners.push(listener); },
    // 改动先交给外壳校验和保存，再以返回值为准广播到所有窗口。
    async update(change) {
      const next = structuredClone(prefs);
      change(next);
      return tauri.core.invoke("set_prefs", { prefs: next });
    },
    async start() {
      if (isLinux) {
        // 走与 Alt+F4 相同的关闭路径，主窗隐藏后监控继续，设置窗正常销毁。
        const closeWindow = () => tauri.window.getCurrentWindow().close()
          .catch(error => console.error("请求关闭窗口失败", error));
        document.querySelector(".window-close").addEventListener("click", closeWindow);
        if (document.body.classList.contains("settings")) {
          document.addEventListener("keydown", event => {
            if (event.key === "Escape" && !event.defaultPrevented) closeWindow();
          });
        }
      }
      tauri.event.listen("prefs", event => adopt(event.payload));
      adopt(await tauri.core.invoke("get_prefs"));
    },
    translate(root = document) {
      for (const node of root.querySelectorAll("[data-i18n]")) node.textContent = novaText(language, node.dataset.i18n);
      for (const node of root.querySelectorAll("[data-i18n-title]")) node.title = novaText(language, node.dataset.i18nTitle);
      for (const node of root.querySelectorAll("[data-i18n-aria-label]")) {
        node.setAttribute("aria-label", novaText(language, node.dataset.i18nAriaLabel, {
          metric: node.dataset.i18nMetric ? novaText(language, node.dataset.i18nMetric) : ""
        }));
      }
    }
  };
})();
