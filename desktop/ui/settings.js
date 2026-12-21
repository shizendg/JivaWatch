// 设置窗口骨架：只显示分类名称，内容在需求目录 02 的 2.5 实现。
"use strict";
const language = resolveNovaLanguage(navigator.languages?.[0] ?? navigator.language);
for (const node of document.querySelectorAll("[data-i18n]")) node.textContent = novaText(language, node.dataset.i18n);
document.getElementById("pending").textContent = ["tabGeneral", "tabMenu", "tabAlerts", "tabAbout"]
  .map(key => novaText(language, key)).join(" · ");
