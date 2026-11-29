import { exec, shellQuote } from "./vendor/kernelsu.js";

const CONTROLLER = "/data/adb/ssh/bin/ksu-ssh-webui";
const TRASH_ICON = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4.5 7h15M9.5 7V4.5h5V7M6.5 7l1 12.5h9l1-12.5M10 11v5M14 11v5"/></svg>';
const $ = (selector) => document.querySelector(selector);
const state = {
  running: false,
  user: "root",
  settings: {},
  configLoaded: false,
  configDirty: false,
  configBase: "",
  pendingRemove: null,
};
let toastTimer;
let copyTimer;
let keysRequest = 0;
let configRequest = 0;
let keyDialogSession = 0;
let portDialogSession = 0;
let removeDialogSession = 0;
let configWrites = Promise.resolve();

function queueConfigWrite(operation) {
  const pending = configWrites.then(operation);
  configWrites = pending.catch(() => {});
  return pending;
}

const PAGE_TITLES = { home: "KernelSU SSH", keys: "Access", advanced: "Config" };

async function showPage(name) {
  $("#page-title").textContent = PAGE_TITLES[name];
  document.querySelectorAll(".page-panel").forEach((panel) => {
    const active = panel.dataset.page === name;
    panel.hidden = !active;
    panel.classList.toggle("active", active);
  });
  document.querySelectorAll(".nav-item").forEach((item) => {
    const active = item.dataset.target === name;
    item.classList.toggle("active", active);
    if (active) item.setAttribute("aria-current", "page");
    else item.removeAttribute("aria-current");
  });
  window.scrollTo({ top: 0, behavior: "auto" });
  if (name === "advanced") {
    const requestId = ++configRequest;
    try {
      await configWrites;
      const rows = records(await run(["config", "get"]));
      const encoded = rows[0] && rows[0][1] ? rows[0][1] : "";
      if (requestId !== configRequest) return;
      const decoded = decode(encoded);
      const editor = $("#config-editor");
      if (!state.configDirty && (!state.configLoaded || editor.value === state.configBase)) {
        editor.value = decoded;
        state.configBase = decoded;
        state.configLoaded = true;
      } else if (!state.configLoaded) {
        state.configBase = decoded;
        state.configLoaded = true;
      }
    } catch (error) {
      if (requestId === configRequest) notify(errorMessage(error));
    }
  }
}

async function run(args) {
  if (typeof window.ksu === "undefined") throw new Error("Open this WebUI in KernelSU, APatch, or a WebUI app");
  // ksu.spawn drops the newline after each stdout line, which merges the tab-separated records.
  const command = [CONTROLLER, ...args].map(shellQuote).join(" ");
  let timeout;
  const timedOut = new Promise((_, reject) => {
    timeout = setTimeout(() => reject(new Error("The root command did not respond")), 10000);
  });
  try {
    const { errno, stdout, stderr } = await Promise.race([exec(command), timedOut]);
    if (Number(errno) !== 0) throw new Error(stderr.trim() || `Command failed (${errno})`);
    return stdout;
  } finally { clearTimeout(timeout); }
}

function records(output) {
  return output.replace(/\r?\n$/, "").split("\n").filter(Boolean).map((line) => line.split("\t"));
}

function recordMap(output) {
  const map = {};
  records(output).forEach(([key, value]) => { map[key] = value; });
  return map;
}

function clearElement(element) {
  while (element.firstChild) element.removeChild(element.firstChild);
}

function encode(value) {
  const bytes = new TextEncoder().encode(value);
  let binary = "";
  bytes.forEach((byte) => { binary += String.fromCharCode(byte); });
  return btoa(binary);
}

function decode(value) {
  if (!value) return "";
  const binary = atob(value);
  return new TextDecoder().decode(Uint8Array.from(binary, (char) => char.charCodeAt(0)));
}

function notify(message) {
  const element = $("#toast");
  element.textContent = message;
  element.classList.add("visible");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => element.classList.remove("visible"), 2600);
}

function errorMessage(error) {
  return error instanceof Error ? error.message : String(error);
}

function showUnavailable(error) {
  const message = errorMessage(error);
  const status = $("#status");
  status.dataset.state = "unavailable";
  status.dataset.warn = "0";
  $("#service-title").textContent = "Unavailable";
  $("#service-detail").textContent = message;
  $("#service-detail").hidden = false;
  $("#service-actions").hidden = true;
  $("#service-toggle").hidden = true;
  $("#service-restart").hidden = true;
  $("#address-row").hidden = true;
  document.querySelectorAll(".page-panel button, .page-panel input").forEach((element) => {
    element.disabled = true;
  });
  notify(message);
}

function setBusy(busy) {
  document.querySelectorAll(".page-panel button, .page-panel input").forEach((element) => {
    element.disabled = busy;
  });
  if (!busy) renderSettings();
}

function renderServiceButtons() {
  const actions = $("#service-actions");
  const toggle = $("#service-toggle");
  const restart = $("#service-restart");
  toggle.textContent = state.running ? "Stop" : "Start";
  toggle.className = state.running ? "outlined" : "primary";
  toggle.hidden = false;
  restart.className = "secondary";
  restart.hidden = !state.running;
  actions.hidden = false;
}

async function loadService() {
  const values = recordMap(await run(["state"]));
  state.running = values.state === "running";
  const address = values.address || "";
  const status = $("#status");
  status.dataset.state = state.running ? "running" : "stopped";
  $("#service-title").textContent = state.running ? "Running" : "Stopped";
  const appBound = state.running && values["app-bound"] === "1";
  const unknown = state.running && values["app-bound"] !== "0" && !appBound;
  const warn = unknown || appBound;
  status.dataset.warn = warn ? "1" : "0";
  const detail = $("#service-detail");
  detail.textContent = unknown ? "Cannot verify SSH survives closing the manager"
    : appBound ? "Stops when KernelSU closes. Try Restart"
    : state.running && !address ? "No network"
    : "";
  detail.hidden = detail.textContent === "";
  $("#address-row").hidden = !state.running || !address;
  $("#address-command").textContent = address ? `ssh shell@${address} -p ${values.port}` : "";
  renderServiceButtons();
}

async function copyAddress() {
  const text = $("#address-command").textContent;
  if (!text) return;
  try {
    await navigator.clipboard.writeText(text);
    const row = $("#address-row");
    row.classList.add("copied");
    clearTimeout(copyTimer);
    copyTimer = setTimeout(() => row.classList.remove("copied"), 1600);
    notify("Copied");
  } catch (_error) {
    notify(text);
  }
}

async function serviceAction(action) {
  setBusy(true);
  try {
    await run(["service", action]);
    await loadService();
    notify(action === "restart" ? "SSH restarted" : `SSH ${action === "start" ? "started" : "stopped"}`);
  } catch (error) { notify(errorMessage(error)); }
  finally { setBusy(false); }
}

function keyDetails(info) {
  const match = info.match(/^\d+\s+(\S+)\s+(.+)\s+\(([^)]+)\)$/);
  if (!match) return { fingerprint: info, comment: "SSH key", type: "KEY" };
  return {
    fingerprint: match[1],
    comment: match[2] === "no comment" ? "SSH key" : match[2],
    type: match[3].toUpperCase(),
  };
}

function openRemoveKeyDialog(user, detail, key) {
  removeDialogSession += 1;
  state.pendingRemove = { detail, key, user };
  $("#confirm-remove-key").disabled = false;
  $("#remove-key-copy").textContent = `Remove "${detail.comment}" from ${user}?`;
  $("#remove-key-dialog").showModal();
}

async function loadKeys() {
  const requestId = ++keysRequest;
  const user = state.user;
  const list = $("#key-list");
  list.dataset.user = user;
  list.dataset.empty = "0";
  try {
    const output = await run(["keys", "list", user]);
    if (requestId !== keysRequest) return;
    const rows = records(output);
    clearElement(list);
    list.dataset.empty = rows.length === 0 ? "1" : "0";
    rows.forEach(([, encodedKey, encodedInfo]) => {
      const key = decode(encodedKey);
      const detail = keyDetails(decode(encodedInfo));
      const row = document.createElement("div");
      row.className = "key-row";
      const copy = document.createElement("div");
      copy.className = "key-copy";
      const top = document.createElement("div");
      top.className = "key-top";
      const title = document.createElement("strong");
      title.textContent = detail.comment;
      const type = document.createElement("span");
      type.className = "key-type";
      type.textContent = detail.type;
      top.append(title, type);
      const fingerprint = document.createElement("code");
      fingerprint.textContent = detail.fingerprint;
      copy.append(top, fingerprint);
      const remove = document.createElement("button");
      remove.className = "remove-key";
      remove.type = "button";
      remove.innerHTML = TRASH_ICON;
      remove.setAttribute("aria-label", `Remove ${detail.comment}`);
      remove.addEventListener("click", () => openRemoveKeyDialog(user, detail, key));
      row.append(copy, remove);
      list.append(row);
    });
  } catch (error) {
    if (requestId === keysRequest) {
      clearElement(list);
      notify(errorMessage(error));
    }
  }
}

function selectUser(user, options = {}) {
  if (state.user === user) return;
  state.user = user;
  ["root", "shell"].forEach((name) => {
    const tab = $(`#${name}-tab`);
    const selected = name === user;
    tab.setAttribute("aria-selected", String(selected));
    tab.setAttribute("tabindex", selected ? "0" : "-1");
    if (selected && options.focus && typeof tab.focus === "function") tab.focus();
  });
  const list = $("#key-list");
  clearElement(list);
  list.dataset.empty = "0";
  loadKeys();
}

function onAccountTabKeydown(event) {
  const keys = ["ArrowLeft", "ArrowRight", "Home", "End"];
  if (!keys.includes(event.key)) return;
  event.preventDefault();
  const next = event.key === "Home" ? "root"
    : event.key === "End" ? "shell"
    : state.user === "root" ? "shell" : "root";
  selectUser(next, { focus: true });
}

function renderSettings() {
  $("#autostart").checked = state.settings.autostart === "1";
  $("#port-value").textContent = state.settings.port;
  const passwords = state.settings["password-auth"] === "1";
  const root = state.settings["root-login"];
  $("#password-auth").checked = passwords;
  $("#root-off").checked = root === "disabled";
  $("#root-keys").checked = root === "keys";
  $("#root-password").checked = root === "password";
  $("#root-password").disabled = !passwords;
}

async function loadSettings() {
  state.settings = recordMap(await run(["settings", "get"]));
  renderSettings();
}

function setSetting(name, value, options = {}) {
  return queueConfigWrite(async () => {
    const previous = { ...state.settings };
    let applied = false;
    try {
      await run(["settings", "set", name, value]);
      applied = true;
      await loadSettings();
      if (name !== "autostart") await loadService();
      notify("Saved");
    } catch (error) {
      if (!applied) {
        state.settings = previous;
        renderSettings();
      }
      if (options.rethrow) throw error;
      notify(errorMessage(error));
    }
  });
}

function wireBackdropDismiss(dialog, onDismiss) {
  dialog.addEventListener("click", (event) => {
    if (event.target !== dialog) return;
    const rect = dialog.getBoundingClientRect();
    const inside = event.clientX >= rect.left && event.clientX <= rect.right
      && event.clientY >= rect.top && event.clientY <= rect.bottom;
    if (!inside) {
      if (onDismiss) onDismiss();
      dialog.close("cancel");
    }
  });
  dialog.addEventListener("cancel", () => {
    if (onDismiss) onDismiss();
  });
}

$("#service-toggle").addEventListener("click", () => serviceAction(state.running ? "stop" : "start"));
$("#service-restart").addEventListener("click", () => serviceAction("restart"));
$("#address-row").addEventListener("click", copyAddress);
$("#root-tab").addEventListener("click", () => selectUser("root"));
$("#shell-tab").addEventListener("click", () => selectUser("shell"));
$("#root-tab").addEventListener("keydown", onAccountTabKeydown);
$("#shell-tab").addEventListener("keydown", onAccountTabKeydown);

wireBackdropDismiss($("#key-dialog"), () => { keyDialogSession += 1; });
wireBackdropDismiss($("#port-dialog"), () => { portDialogSession += 1; });
wireBackdropDismiss($("#remove-key-dialog"), () => {
  removeDialogSession += 1;
  state.pendingRemove = null;
});

$("#add-key").addEventListener("click", () => {
  keyDialogSession += 1;
  $("#key-input").value = "";
  $("#key-error").textContent = "";
  $("#key-user").textContent = state.user;
  $("#confirm-key").disabled = false;
  $("#key-dialog").showModal();
});
$("#cancel-key").addEventListener("click", () => {
  keyDialogSession += 1;
  $("#key-dialog").close("cancel");
});
$("#key-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const value = $("#key-input").value.trim();
  const errorBox = $("#key-error");
  if (!value) {
    errorBox.textContent = "Paste a public key";
    return;
  }
  const session = keyDialogSession;
  const targetUser = state.user;
  const confirmButton = $("#confirm-key");
  confirmButton.disabled = true;
  errorBox.textContent = "";
  try {
    await run(["keys", "add", targetUser, encode(value)]);
    if (session === keyDialogSession) $("#key-dialog").close("default");
    if (state.user === targetUser) await loadKeys();
    notify("Key added");
  } catch (error) {
    if (session === keyDialogSession) errorBox.textContent = errorMessage(error);
    else notify(errorMessage(error));
  } finally {
    if (session === keyDialogSession) confirmButton.disabled = false;
  }
});

$("#cancel-remove-key").addEventListener("click", () => {
  removeDialogSession += 1;
  state.pendingRemove = null;
  $("#remove-key-dialog").close("cancel");
});
$("#remove-key-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const target = state.pendingRemove;
  if (!target) {
    $("#remove-key-dialog").close("cancel");
    return;
  }
  const session = removeDialogSession;
  const confirmButton = $("#confirm-remove-key");
  confirmButton.disabled = true;
  try {
    await run(["keys", "delete", target.user, encode(target.key)]);
    if (session === removeDialogSession) {
      state.pendingRemove = null;
      $("#remove-key-dialog").close("default");
    }
    if (state.user === target.user) await loadKeys();
    notify("Key removed");
  } catch (error) {
    if (session === removeDialogSession) {
      state.pendingRemove = null;
      $("#remove-key-dialog").close("cancel");
    }
    notify(errorMessage(error));
  } finally {
    if (session === removeDialogSession) confirmButton.disabled = false;
  }
});

$("#autostart").addEventListener("change", (event) => setSetting("autostart", event.target.checked ? "1" : "0"));
$("#password-auth").addEventListener("change", (event) => setSetting("password-auth", event.target.checked ? "1" : "0"));
["root-off", "root-keys", "root-password"].forEach((id) => {
  $(`#${id}`).addEventListener("change", (event) => {
    if (event.target.checked) return setSetting("root-login", event.target.value);
  });
});

$("#port-row").addEventListener("click", () => {
  portDialogSession += 1;
  $("#port-input").value = state.settings.port;
  $("#port-error").textContent = "";
  $("#confirm-port").disabled = false;
  $("#port-dialog").showModal();
});
$("#cancel-port").addEventListener("click", () => {
  portDialogSession += 1;
  $("#port-dialog").close("cancel");
});
$("#port-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const value = $("#port-input").value.trim();
  const port = Number(value);
  const errorBox = $("#port-error");
  if (!value || !Number.isInteger(port) || port < 1 || port > 65535) {
    errorBox.textContent = "Port must be between 1 and 65535";
    return;
  }
  const session = portDialogSession;
  const confirmButton = $("#confirm-port");
  confirmButton.disabled = true;
  errorBox.textContent = "";
  try {
    await setSetting("port", String(port), { rethrow: true });
    if (session === portDialogSession) $("#port-dialog").close("default");
  } catch (error) {
    if (session === portDialogSession) errorBox.textContent = errorMessage(error);
    else notify(errorMessage(error));
  } finally {
    if (session === portDialogSession) confirmButton.disabled = false;
  }
});

document.querySelectorAll(".nav-item").forEach((item) => {
  item.addEventListener("click", () => showPage(item.dataset.target));
});
$("#config-editor").addEventListener("input", () => {
  state.configDirty = !state.configLoaded || $("#config-editor").value !== state.configBase;
});
$("#save-config").addEventListener("click", async () => {
  const button = $("#save-config");
  button.disabled = true;
  try {
    await queueConfigWrite(async () => {
      if (!state.configLoaded) {
        throw new Error("Configuration is still loading.");
      }
      const value = $("#config-editor").value;
      configRequest += 1;
      await run(["config", "save", encode(value), encode(state.configBase)]);
      state.configBase = value;
      state.configDirty = false;
      await Promise.all([loadSettings(), loadService()]);
      notify("Saved");
    });
  }
  catch (error) { notify(errorMessage(error)); }
  finally { button.disabled = false; }
});

function markReady() {
  if (document.documentElement) document.documentElement.classList.add("ready");
}

Promise.all([loadService(), loadSettings(), loadKeys()])
  .catch(showUnavailable)
  .then(markReady, markReady);
