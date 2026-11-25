import assert from "node:assert/strict";

// Simulate older Android WebViews lacking Object.fromEntries, Promise.prototype.finally,
// and Element.prototype.replaceChildren.
delete Object.fromEntries;
delete Promise.prototype.finally;

class Element {
  constructor(dataset = {}) {
    this.dataset = dataset;
    this.listeners = {};
    this.attributes = {};
    this.children = [];
    this.classList = { add() {}, remove() {}, toggle() {} };
    this.lastChild = { textContent: "" };
    this.textContent = "";
    this.value = "";
    this.checked = false;
    this.disabled = false;
    this.hidden = false;
    this.open = false;
    this.focused = false;
  }
  get firstChild() { return this.children[0] || null; }
  addEventListener(name, listener) { this.listeners[name] = listener; }
  trigger(name, extra = {}) {
    return this.listeners[name]({ target: this, preventDefault() {}, ...extra });
  }
  setAttribute(name, value) { this.attributes[name] = String(value); }
  getAttribute(name) { return this.attributes[name]; }
  removeAttribute(name) { delete this.attributes[name]; }
  append(...nodes) { this.children.push(...nodes); }
  removeChild(node) {
    const idx = this.children.indexOf(node);
    if (idx !== -1) this.children.splice(idx, 1);
    return node;
  }
  showModal() { this.open = true; }
  close() { this.open = false; }
  focus() { this.focused = true; }
}

const ids = new Map();
const get = (id) => {
  if (!ids.has(id)) ids.set(id, new Element());
  return ids.get(id);
};
const panels = [new Element({ page: "home" }), new Element({ page: "advanced" })];
const home = new Element({ target: "home" });
const advanced = new Element({ target: "advanced" });
globalThis.document = {
  documentElement: new Element(),
  createElement() { return new Element(); },
  querySelector(selector) { return get(selector.slice(1)); },
  querySelectorAll(selector) {
    if (selector === ".page-panel") return panels;
    if (selector === ".nav-item") return [home, advanced];
    return [];
  },
};
globalThis.window = globalThis;
window.scrollTo = () => {};
globalThis.atob = (value) => Buffer.from(value, "base64").toString("binary");
globalThis.btoa = (value) => Buffer.from(value, "binary").toString("base64");

let config = "Port 22\nPasswordAuthentication yes\nPermitRootLogin prohibit-password\n";
let completedSets = 0;
let appBound = "0";
let statePort = "22";
let failPortSet = false;
let configGetDelay = 0;
let keysListDelay = 0;
let keysAddDelay = 0;
const rootKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKey root@laptop";
const rootInfo = "256 SHA256:testfingerprint root@laptop (ED25519)";
const keysByUser = {
  root: [{ key: rootKey, info: rootInfo }],
  shell: [],
};
const deletedKeys = [];
globalThis.ksu = {
  exec(commandLine, _options, callbackName) {
    const [command, ...args] = [...commandLine.matchAll(/'([^']*)'/g)].map((match) => match[1]);
    assert.equal(command, "/data/adb/ssh/bin/ksu-ssh-webui");
    const snapshot = config;
    const delay = args[0] === "settings" && args[1] === "set" ? 20
      : args[0] === "config" && args[1] === "get" ? configGetDelay
      : args[0] === "keys" && args[1] === "list" ? keysListDelay
      : args[0] === "keys" && args[1] === "add" ? keysAddDelay
      : 0;
    setTimeout(() => {
      let errno = 0;
      let output = "";
      let stderr = "";
      if (args[0] === "state") {
        output = `state\trunning\nport\t${statePort}\naddress\t192.168.1.42\napp-bound\t${appBound}\n`;
      }
      if (args[0] === "keys" && args[1] === "list") {
        output = (keysByUser[args[2]] || [])
          .map(({ key, info }) => `key\t${Buffer.from(key).toString("base64")}\t${Buffer.from(info).toString("base64")}`)
          .join("\n");
        if (output) output += "\n";
      }
      if (args[0] === "keys" && args[1] === "add") {
        const key = Buffer.from(args[3], "base64").toString();
        keysByUser[args[2]].push({ key, info: "256 SHA256:added added@host (ED25519)" });
      }
      if (args[0] === "keys" && args[1] === "delete") {
        const key = Buffer.from(args[3], "base64").toString();
        deletedKeys.push({ user: args[2], key });
        keysByUser[args[2]] = keysByUser[args[2]].filter((entry) => entry.key !== key);
      }
      if (args[0] === "settings" && args[1] === "get") {
        const portMatch = config.match(/^Port\s+(\d+)/m);
        const port = portMatch ? portMatch[1] : "22";
        output = `autostart\t1\nport\t${port}\npassword-auth\t${config.includes("PasswordAuthentication yes") ? 1 : 0}\nroot-login\t${config.includes("PermitRootLogin no") ? "disabled" : "keys"}\n`;
      }
      if (args[0] === "settings" && args[1] === "set") {
        if (args[2] === "port" && failPortSet) {
          errno = 1;
          stderr = "Could not apply the new config. Restored the previous config.\n";
        } else {
          const directive = args[2] === "port" ? "Port"
            : args[2] === "password-auth" ? "PasswordAuthentication" : "PermitRootLogin";
          const value = args[2] === "port" ? args[3]
            : args[2] === "password-auth" ? (args[3] === "1" ? "yes" : "no")
            : (args[3] === "disabled" ? "no" : "prohibit-password");
          config = snapshot.replace(new RegExp(`^${directive} .*`, "m"), `${directive} ${value}`);
          if (args[2] === "port") statePort = value;
          completedSets++;
        }
      }
      if (args[0] === "config" && args[1] === "get") {
        output = `config\t${Buffer.from(snapshot).toString("base64")}\n`;
      }
      if (args[0] === "config" && args[1] === "save") {
        if (args.length >= 4 && Buffer.from(args[3], "base64").toString() !== config) {
          errno = 1;
          stderr = "Configuration changed. Reload the WebUI before saving your edits.\n";
        } else {
          config = Buffer.from(args[2], "base64").toString();
          const portMatch = config.match(/^Port\s+(\d+)/m);
          if (portMatch) statePort = portMatch[1];
        }
      }
      window[callbackName](errno, output, stderr);
    }, delay);
  },
};

await import("../module_data/webroot/app.js");
for (let attempt = 0; get("port-value").textContent !== "22"; attempt++) {
  assert.ok(attempt < 100, "initial settings did not load");
  await new Promise((resolve) => setTimeout(resolve, 5));
}

if (process.argv[2] === "stale") {
  configGetDelay = 20;
  const firstOpen = advanced.trigger("click");
  get("config-editor").value = "Port 2200\nPasswordAuthentication no\nPermitRootLogin no\n";
  get("config-editor").trigger("input");
  await firstOpen;
  assert.equal(get("config-editor").value, "Port 2200\nPasswordAuthentication no\nPermitRootLogin no\n", "initial config load overwrote user typing");
  await get("save-config").trigger("click");
  assert.match(config, /Port 2200/, "saving after early typing failed");
  assert.equal(get("port-value").textContent, "2200", "Home port did not refresh after Advanced save");
  assert.equal(get("address-command").textContent, "ssh shell@192.168.1.42 -p 2200", "connect command did not refresh after Advanced save");
  assert.equal(get("password-auth").checked, false, "Home password-auth did not refresh after Advanced save");
  assert.equal(get("root-off").checked, true, "Home root-login did not refresh after Advanced save");

  // An in-flight config get started before save must not revert editor or configBase.
  configGetDelay = 30;
  const slowGet = advanced.trigger("click");
  get("config-editor").value = "Port 2205\nPasswordAuthentication yes\nPermitRootLogin prohibit-password\n";
  get("config-editor").trigger("input");
  await get("save-config").trigger("click");
  await slowGet;
  assert.match(get("config-editor").value, /Port 2205/, "pre-save config get reverted editor after save");
  assert.equal(get("port-value").textContent, "2205");

  config = "Port 22\nPasswordAuthentication yes\nPermitRootLogin prohibit-password\n";
  configGetDelay = 0;
  await home.trigger("click");
  get("password-auth").checked = false;
  await get("password-auth").trigger("change");
  await advanced.trigger("click");
  assert.match(get("config-editor").value, /PasswordAuthentication no/);
  await get("save-config").trigger("click");
  assert.match(config, /PasswordAuthentication no/, "Advanced restored stale password settings");
  get("config-editor").value += "# local draft\n";
  get("config-editor").trigger("input");
  config = config.replace("Port 22", "Port 2222");
  await get("save-config").trigger("click");
  assert.match(config, /Port 2222/, "saving a draft overwrote an external change");
  assert.match(get("toast").textContent, /Configuration changed/);
} else if (process.argv[2] === "concurrent") {
  get("password-auth").checked = false;
  const first = get("password-auth").trigger("change");
  get("root-off").checked = true;
  get("root-off").value = "disabled";
  const second = get("root-off").trigger("change");
  await Promise.all([first, second]);
  assert.equal(completedSets, 2);
  assert.match(config, /PasswordAuthentication no/, "password setting was lost");
  assert.match(config, /PermitRootLogin no/, "root setting was lost");
} else if (process.argv[2] === "state") {
  assert.equal(get("service-toggle").textContent, "Stop");
  assert.equal(get("autostart").checked, true);
  assert.equal(get("address-row").hidden, false);
  assert.equal(get("address-command").textContent, "ssh shell@192.168.1.42 -p 22");
  assert.equal(get("service-detail").hidden, true);
  for (const [value, message] of [["1", "Stops when KernelSU closes. Try Restart"], ["unknown", "Cannot verify SSH survives closing the manager"]]) {
    appBound = value;
    await get("service-restart").trigger("click");
    assert.equal(get("service-detail").hidden, false);
    assert.equal(get("service-detail").textContent, message);
  }
  appBound = "0";
  await get("service-restart").trigger("click");
  assert.equal(get("service-detail").hidden, true);
  assert.equal(get("address-command").textContent, "ssh shell@192.168.1.42 -p 22");

  // Port change reloads in place without showing a restart warning.
  get("port-row").trigger("click");
  get("port-input").value = "2222";
  await get("port-form").trigger("submit");
  assert.equal(get("port-dialog").open, false);
  assert.equal(get("port-value").textContent, "2222");
  assert.equal(get("address-command").textContent, "ssh shell@192.168.1.42 -p 2222");
  assert.equal(get("service-detail").hidden, true);
  assert.equal(get("service-restart").className, "secondary");
  assert.equal(get("toast").textContent, "Saved");

  // Failed reload keeps dialog open with the rollback error and restores the displayed port.
  failPortSet = true;
  get("port-row").trigger("click");
  get("port-input").value = "80";
  await get("port-form").trigger("submit");
  assert.equal(get("port-dialog").open, true);
  assert.match(get("port-error").textContent, /Restored the previous config/);
  assert.equal(get("port-value").textContent, "2222");
  get("cancel-port").trigger("click");
  failPortSet = false;

  // Root key rendered; switching tab clears stale rows immediately and delete stays bound to root.
  assert.equal(get("key-list").children.length, 1);
  const removeButton = get("key-list").children[0].children[1];
  keysListDelay = 25;
  get("root-tab").trigger("keydown", { key: "ArrowRight" });
  assert.equal(get("shell-tab").getAttribute("aria-selected"), "true");
  assert.equal(get("shell-tab").getAttribute("tabindex"), "0");
  assert.equal(get("root-tab").getAttribute("tabindex"), "-1");
  assert.equal(get("key-list").children.length, 0, "stale root keys stayed visible while shell keys loaded");
  await new Promise((resolve) => setTimeout(resolve, 40));

  keysListDelay = 0;
  removeButton.trigger("click");
  assert.match(get("remove-key-copy").textContent, /from root\?/);
  await get("remove-key-form").trigger("submit");
  assert.deepEqual(deletedKeys, [{ user: "root", key: rootKey }]);

  // Cancelling and reopening key dialog must prevent the stale request from closing the new dialog.
  keysAddDelay = 30;
  get("add-key").trigger("click");
  get("key-input").value = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINewKey phone@host";
  const slowAdd = get("key-form").trigger("submit");
  get("cancel-key").trigger("click");
  get("add-key").trigger("click");
  assert.equal(get("key-dialog").open, true);
  await slowAdd;
  assert.equal(get("key-dialog").open, true, "cancelled add closed the reopened dialog");
  assert.equal(get("confirm-key").disabled, false);

  // Repairing an empty sshd_config from Advanced must decode cleanly and allow saving.
  config = "";
  await advanced.trigger("click");
  assert.equal(get("config-editor").value, "");
  get("config-editor").value = "Port 2222\nPasswordAuthentication yes\nPermitRootLogin prohibit-password\n";
  get("config-editor").trigger("input");
  await get("save-config").trigger("click");
  assert.match(config, /Port 2222/, "could not save repaired empty sshd_config");
} else {
  assert.fail("choose stale, concurrent or state");
}

console.log(`webui app ${process.argv[2]} test passed`);
