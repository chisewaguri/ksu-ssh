// Adapted from kernelsu-alt 3.3.0 by KOWX712 with legacy ksu.exec fallback in spawn().
// Derived from KernelSU and vendored under Apache-2.0. See LICENSE-kernelsu.txt.
let callbackCounter = 0;
function getUniqueCallbackName(prefix) {
  return `${prefix}_callback_${Date.now()}_${callbackCounter++}`;
}

export function isKsuWebui() {
  return typeof window !== "undefined" && typeof window.ksu !== "undefined";
}

export function exec(command, options = {}) {
  return new Promise((resolve, reject) => {
    const name = getUniqueCallbackName("exec");
    window[name] = (errno, stdout, stderr) => {
      resolve({ errno, stdout, stderr });
      delete window[name];
    };
    if (!isKsuWebui()) {
      resolve({ errno: 1, stdout: "", stderr: "ksu is not defined" });
      delete window[name];
      return;
    }
    try { ksu.exec(command, JSON.stringify(options), name); }
    catch (error) { reject(error); delete window[name]; }
  });
}

class Stdio {
  constructor() { this.listeners = {}; }
  on(event, listener) {
    if (!this.listeners[event]) this.listeners[event] = [];
    this.listeners[event].push(listener);
  }
  emit(event, ...args) {
    if (this.listeners[event]) this.listeners[event].forEach((listener) => listener(...args));
  }
}

class ChildProcess {
  constructor() {
    this.listeners = {};
    this.stdin = new Stdio();
    this.stdout = new Stdio();
    this.stderr = new Stdio();
  }
  on(event, listener) { Stdio.prototype.on.call(this, event, listener); }
  emit(event, ...args) { Stdio.prototype.emit.call(this, event, ...args); }
}

export function shellQuote(value) {
  return `'${String(value).replace(/'/g, `'\\''`)}'`;
}

export function spawn(command, args = [], options = {}) {
  if (!Array.isArray(args)) { options = args; args = []; }
  const child = new ChildProcess();
  const name = getUniqueCallbackName("spawn");
  window[name] = child;
  child.on("exit", () => { delete window[name]; });
  if (!isKsuWebui()) {
    setTimeout(() => {
      child.stderr.emit("data", "ksu is not defined");
      child.emit("exit", 1);
    }, 0);
    return child;
  }
  if (typeof ksu.spawn !== "function" && typeof ksu.exec === "function") {
    const commandLine = [command, ...args].map(shellQuote).join(" ");
    window[name] = (errno, stdout, stderr) => {
      if (stdout) child.stdout.emit("data", stdout);
      if (stderr) child.stderr.emit("data", stderr);
      child.emit("exit", errno);
    };
    try { ksu.exec(commandLine, JSON.stringify(options), name); }
    catch (error) {
      setTimeout(() => {
        child.emit("error", error);
        delete window[name];
      }, 0);
    }
    return child;
  }
  try { ksu.spawn(command, JSON.stringify(args), JSON.stringify(options), name); }
  catch (error) {
    setTimeout(() => {
      child.emit("error", error);
      delete window[name];
    }, 0);
  }
  return child;
}

export function fullScreen(value) {
  if (isKsuWebui()) ksu.fullScreen(value);
}

export function enableEdgeToEdge(value) {
  return new Promise((resolve, reject) => {
    if (typeof window !== "undefined" && window.ksu && typeof window.ksu.enableEdgeToEdge === "function") {
      ksu.enableEdgeToEdge(value);
      resolve(true);
      return;
    }
    if (typeof window !== "undefined" && window.ksu && typeof window.ksu.enableInsets === "function") {
      ksu.enableInsets(value);
      resolve(true);
      return;
    }
    reject(new Error(isKsuWebui() ? "enableEdgeToEdge is not supported" : "ksu is not defined"));
  });
}

export function toast(message) {
  if (isKsuWebui()) ksu.toast(message);
  else console.log(message);
}

export function exit() {
  if (isKsuWebui()) ksu.exit();
}
