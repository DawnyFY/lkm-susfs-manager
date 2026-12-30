import { createApp } from "vue";
import App from "./App.vue";
import { initI18n } from "./i18n";
import { applyNavPos, applyTheme, currentNavPos, currentTheme, navPosFromQuery, themeFromQuery } from "./theme";
import "./styles/base.css";

// ?theme=warm / ?nav=top 只影响本次渲染，不落盘
applyTheme(themeFromQuery() ?? currentTheme());
applyNavPos(navPosFromQuery() ?? currentNavPos());
initI18n();
createApp(App).mount("#app");
