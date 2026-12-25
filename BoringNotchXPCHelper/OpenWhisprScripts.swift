//
//  OpenWhisprScripts.swift
//  BoringNotchXPCHelper
//
//  The link that runs inside OpenWhispr. Nothing on disk changes: it goes when OpenWhispr quits, and without the notch
//  it puts everything back.
//

import Foundation

enum OpenWhisprScripts {
    /// Both scripts in one call, for OpenWhispr's main process.
    static func link(socket: String) -> String { "(\(main))(\(quoted(socket)), \(quoted(page)))" }

    private static func quoted(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed)
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    /// Takes the circle's window to the notch: hides it, and passes on what the page says.
    private static let main = #"""
    (path, page) => {
      const { app, BrowserWindow } = process.mainModule.require('electron');
      const net = process.mainModule.require('net');
      const key = Symbol.for('boring.notch.link');
      // One link at a time.
      globalThis[key]?.stop();

      let socket = null, timer = null, isOver = false;
      let circle = null, isHidden = false, wantsHidden = false, mouse = null, run = 0;

      // OpenWhispr's other windows have something after the "?" of their address.
      const isCircle = window => {
        try {
          const url = new URL(window.webContents.getURL());
          return url.pathname.endsWith('/index.html') && !url.search;
        } catch { return false; }
      };
      const send = report => { if (socket && !socket.destroyed) socket.write(JSON.stringify(report) + '\n'); };

      const hide = on => {
        if (on === isHidden || !circle || circle.isDestroyed()) return;
        isHidden = on;
        if (on) {
          circle.setOpacity(0);
          // An invisible window must not catch clicks. What OpenWhispr asks for meanwhile waits until the window is back.
          mouse = null;
          BrowserWindow.prototype.setIgnoreMouseEvents.call(circle, true);
          circle.setIgnoreMouseEvents = (...options) => { mouse = options; };
        } else {
          delete circle.setIgnoreMouseEvents;
          circle.setIgnoreMouseEvents(...(mouse ?? [true, { forward: true }]));
          circle.setOpacity(1);
        }
      };

      // Passes on every change of the page and, while the microphone is on, how loud it is.
      const follow = async contents => {
        const own = ++run;
        try {
          await contents.executeJavaScript(page);
          let seen = 0;
          while (own === run && socket && !contents.isDestroyed()) {
            const { version, level, page: state } = await contents.executeJavaScript(`__notchLink.next(${seen})`);
            seen = version;
            if (own === run && (state || level !== null)) send({ ...(state && { page: state }), ...(level !== null && { level }) });
          }
        } catch (error) { send({ error: String(error) }); }
      };

      const attach = window => {
        if (circle !== window) {
          circle = window;
          isHidden = false;
          window.webContents.on('dom-ready', () => { if (circle === window && socket) follow(window.webContents); });
        }
        hide(wantsHidden);
        follow(window.webContents);
      };
      const onWindow = (_, window) => window.webContents.once('dom-ready', () => { if (socket && isCircle(window)) attach(window); });
      app.on('browser-window-created', onWindow);

      const receive = line => {
        let message;
        try { message = JSON.parse(line); } catch { return; }
        if ('hide' in message) hide(wantsHidden = message.hide);
        if (message.act && circle && !circle.isDestroyed()) {
          const values = [message.act, message.message ?? null, message.button ?? null].map(value => JSON.stringify(value));
          circle.webContents.executeJavaScript(`__notchLink.act(${values})`).catch(() => {});
        }
      };
      const connect = () => {
        if (isOver) return;
        const own = net.createConnection(path);
        let text = '';
        own.setEncoding('utf8');
        own.on('connect', () => {
          socket = own;
          send({ version: app.getVersion() });
          const window = BrowserWindow.getAllWindows().find(isCircle);
          if (window) attach(window);
        });
        own.on('data', data => {
          const lines = (text + data).split('\n');
          text = lines.pop();
          lines.forEach(receive);
        });
        own.on('error', () => {});
        // Without the notch the circle comes back. The link waits for the notch to return.
        own.on('close', () => {
          if (socket === own) {
            socket = null;
            run++;
            hide(false);
          }
          if (!isOver) timer = setTimeout(connect, 2000);
        });
      };
      globalThis[key] = {
        stop() {
          isOver = true;
          clearTimeout(timer);
          app.off('browser-window-created', onWindow);
          hide(false);
          socket?.destroy();
        },
      };
      connect();
      return process.pid;
    }
    """#

    /// Runs in the circle's own page.
    private static let page = #"""
    (() => {
      const edition = 1;
      if (window.__notchLink?.edition === edition) return true;

      let analyser = null, samples = null, silent = 0;
      const waiting = new Set();
      const wakeAll = () => { for (const wake of waiting) wake(); };

      // OpenWhispr measures the microphone for its own bars. Listen in on that, so no second recording is needed.
      const createAnalyser = BaseAudioContext.prototype.createAnalyser;
      BaseAudioContext.prototype.createAnalyser = function (...options) {
        analyser = createAnalyser.apply(this, options);
        silent = 0;
        wakeAll();
        return analyser;
      };
      // How loud the last 35 ms were, or null while the microphone is off.
      const level = () => {
        if (analyser?.context.state === 'closed') analyser = null;
        if (analyser?.context.state !== 'running') return null;
        if (samples?.length !== analyser.fftSize) samples = new Float32Array(analyser.fftSize);
        analyser.getFloatTimeDomainData(samples);
        const count = Math.min(samples.length, Math.max(256, Math.round(analyser.context.sampleRate * 0.035)));
        let sum = 0;
        for (let i = samples.length - count; i < samples.length; i++) sum += samples[i] * samples[i];
        silent = sum ? 0 : silent + 1;
        return Math.sqrt(sum / count);
      };

      const ids = new WeakMap();
      let lastID = 0;
      const text = element => (element.innerText ?? '').trim();
      const toasts = () => [...document.querySelectorAll('[data-toast-viewport] section')];
      // Without the small buttons that copy a part of the message.
      const buttons = toast => [...toast.querySelectorAll('button')]
        .filter(button => !button.closest('details, .font-mono') && !button.parentElement.querySelector(':scope > code'));
      const closeButton = toast => toast.parentElement.querySelector(':scope > button');
      const describe = toast => {
        if (!ids.has(toast)) ids.set(toast, ++lastID);
        const [title, ...rest] = [...toast.querySelectorAll('p, .font-mono > span, code')].map(text).filter(Boolean);
        return {
          id: ids.get(toast), title: title ?? '', text: rest.join('\n'), isError: toast.getAttribute('role') === 'alert',
          actions: buttons(toast).map(button => text(button) || button.getAttribute('aria-label') || ''),
          canDismiss: !!closeButton(toast),
        };
      };
      const read = () => {
        const panel = document.querySelector('.live-transcript-panel');
        const isOpen = panel && panel.getAttribute('aria-hidden') !== 'true';
        return {
          label: document.querySelector('.voice-pill-control')?.getAttribute('aria-label') ?? null,
          words: isOpen ? panel.querySelector('p.select-text')?.textContent ?? '' : null,
          messages: toasts().map(describe),
        };
      };

      let version = 1, page = read(), last = JSON.stringify(page);
      new MutationObserver(() => {
        const now = read(), json = JSON.stringify(now);
        if (json === last) return;
        [page, last] = [now, json];
        version++;
        wakeAll();
      }).observe(document.documentElement, {
        subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ['aria-hidden', 'aria-label', 'role'],
      });

      window.__notchLink = {
        edition,
        // Answers once the page differs from the version already seen, or with the next loudness while the microphone is on.
        async next(seen) {
          if (seen === version) await new Promise(done => {
            const wake = () => { clearTimeout(timer); waiting.delete(wake); done(); };
            const timer = setTimeout(wake, !analyser ? 1000 : silent > 60 ? 250 : 30);
            waiting.add(wake);
          });
          return { version, level: level(), page: seen === version ? undefined : page };
        },
        act(name, message, button) {
          const toast = toasts().find(toast => ids.get(toast) === message);
          if (name === 'collapse') [...document.querySelectorAll('.live-transcript-panel footer button')].pop()?.click();
          if (name === 'assistant') window.electronAPI?.openAgentWindow?.();
          if (name === 'meeting') window.electronAPI?.startManualMeeting?.();
          if (!toast) return;
          if (name === 'press') buttons(toast)[button]?.click();
          if (name === 'dismiss') closeButton(toast)?.click();
          // OpenWhispr keeps a message while the pointer is on it.
          if (name === 'hover') toast.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
          if (name === 'leave') toast.dispatchEvent(new MouseEvent('mouseout', { bubbles: true }));
        },
      };
      return true;
    })()
    """#
}
