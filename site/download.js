"use strict";

const previews = document.querySelectorAll(".switch button");
for (const item of previews) {
  item.addEventListener("click", () => {
    for (const choice of previews) {
      choice.setAttribute("aria-pressed", String(choice === item));
      document.getElementById(choice.getAttribute("aria-controls")).hidden = choice !== item;
    }
    const image = document.getElementById(item.getAttribute("aria-controls"));
    document.getElementById("full-preview").setAttribute("href", image.getAttribute("src"));
  });
}

const section = document.getElementById("downloads");
const buttons = section.querySelectorAll("button[data-platform]");
const feedback = document.getElementById("feedback");
const platforms = {
  macos: { title: "macOS", suffix: "macOS-arm64.dmg", format: "DMG" },
  windows: { title: "Windows", suffix: "Windows-x64-Setup.exe", format: "EXE" },
};
const verified = new Map();
let busy = false;

function statusText(state, text) {
  feedback.dataset.state = state;
  feedback.querySelector("span").textContent = text;
}

function buttonText(button, text) {
  button.querySelector("span").textContent = text;
  button.setAttribute("aria-label", text + " · " + platforms[button.dataset.platform].title);
}

async function digest(data) {
  const bytes = await crypto.subtle.digest("SHA-256", data);
  return Array.from(new Uint8Array(bytes), n => n.toString(16).padStart(2, "0")).join("");
}

class VerificationError extends Error {}

async function readFile(url, limit, signal) {
  const response = await fetch(url, {
    mode: "same-origin", credentials: "omit", redirect: "error", cache: "no-store", signal,
  });
  if (response.status === 404 || response.status === 410) {
    throw new VerificationError("当前版本暂不可用，未保存。请刷新页面重试。");
  }
  if (!response.ok) throw new Error("Download failed");
  if (Number(response.headers.get("Content-Length")) > limit) throw new VerificationError();
  const body = await response.arrayBuffer();
  if (body.byteLength > limit) throw new VerificationError();
  return body;
}

async function verifiedFile(button, platform) {
  if (!window.isSecureContext || !window.crypto?.subtle?.digest) {
    throw new VerificationError("无法校验，未保存。请用支持 Web Crypto 的浏览器访问 HTTPS 页面。");
  }
  const { tag, manifest } = section.dataset;
  if (!/^v[0-9]+\.[0-9]+\.[0-9]+$/.test(tag)) throw new VerificationError();
  const folder = "./releases/" + tag + "/";
  const name = "Tailnet-CN-" + tag.slice(1) + "-" + platform.suffix;
  const request = new AbortController();
  const timer = setTimeout(() => request.abort(), 60000);
  try {
    buttonText(button, "下载中");
    statusText("loading", "正在获取 " + platform.title + " " + tag + " 安装包…");
    const listing = await readFile(folder + "manifest.json", 8192, request.signal);
    if (await digest(listing) !== manifest) throw new VerificationError("版本清单不一致，未保存。请刷新页面后重试。");
    const release = JSON.parse(new TextDecoder().decode(listing));
    const file = release.files[button.dataset.platform];
    if (release.tag !== tag || file.name !== name || !Number.isSafeInteger(file.size)
        || file.size < 1 || file.size > 50 * 1024 * 1024 || !/^[a-f0-9]{64}$/.test(file.sha256)) {
      throw new VerificationError();
    }
    const data = await readFile(folder + name, file.size, request.signal);
    buttonText(button, "校验中");
    statusText("checking", "正在本机校验 " + platform.title + " 安装包的 SHA-256…");
    if (data.byteLength !== file.size || await digest(data) !== file.sha256) throw new VerificationError();
    // Keep only the checked bytes. Saving never navigates to or fetches the asset URL again.
    return { name, blob: new Blob([data], { type: "application/octet-stream" }) };
  } finally {
    clearTimeout(timer);
  }
}

function requestSave(file) {
  const link = document.createElement("a");
  link.href = URL.createObjectURL(file.blob);
  link.download = file.name;
  link.hidden = true;
  document.body.append(link);
  try {
    link.click();
  } finally {
    link.remove();
    // A download may start after the click handler returns, especially in WebKit.
    setTimeout(() => URL.revokeObjectURL(link.href), 60000);
  }
}

async function download(button) {
  if (busy) return;
  busy = true;
  const key = button.dataset.platform;
  const platform = platforms[key];
  for (const item of buttons) item.setAttribute("aria-disabled", "true");
  button.classList.add("busy");
  try {
    if (!verified.has(key)) verified.set(key, await verifiedFile(button, platform));
    requestSave(verified.get(key));
    statusText("success", platform.title + " 校验通过，已请求保存。未弹出下载时可点「再次保存」。");
    buttonText(button, "再次保存");
  } catch (error) {
    if (verified.has(key)) {
      statusText("error", platform.title + " 校验通过，无法请求保存。请点「再次保存」。");
      buttonText(button, "再次保存");
    } else {
      const reason = error instanceof VerificationError
        ? error.message || "文件与发布包不符，未保存。请重试。"
        : "下载或校验失败，未保存。请检查网络后重试。";
      statusText("error", platform.title + " · " + reason);
      buttonText(button, "重试 " + platform.format);
    }
  } finally {
    button.classList.remove("busy");
    for (const item of buttons) item.removeAttribute("aria-disabled");
    busy = false;
  }
}

for (const button of buttons) {
  button.addEventListener("keydown", event => {
    if (event.repeat && (event.key === "Enter" || event.key === " ")) event.preventDefault();
  });
  button.addEventListener("click", event => {
    if (event.detail < 2) download(button);
  });
  button.disabled = false;
}
