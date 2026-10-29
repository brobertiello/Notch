import Foundation

/// Fullscreen inside the notch. WebKit's own element fullscreen moves the web view into a
/// window covering the whole display, so it stays off; this page-world script stands in for the
/// Fullscreen API instead. The requesting element is pinned over the page's viewport (inline
/// `!important` styles, so it also works inside shadow roots), the usual properties and events
/// report fullscreen, and the top frame tells the app so the Web page can hide its toolbar and
/// give the whole page area to the web view.
///
/// Embedded players (YouTube in an iframe) fill their frame first; the frame then asks its
/// parent, which pins the iframe element, up to the top frame. Esc, `exitFullscreen()` or a
/// player's own button leave again.
enum WebFullscreen {
    /// Message handler name; the body is `true` (entered) or `false` (left).
    static let messageName = "notchFullscreen"

    static let script = """
    (() => {
      if (window.__notchFullscreen) return;
      window.__notchFullscreen = true;
      const isTop = window === window.top;
      const FILL = {
        position: 'fixed', top: '0', left: '0', right: '0', bottom: '0',
        width: '100vw', height: '100vh', 'max-width': 'none', 'max-height': 'none',
        'min-width': '0', 'min-height': '0', margin: '0', 'box-sizing': 'border-box',
        'z-index': '2147483647', transform: 'none'
      };
      // Ancestors with these would become the containing block of a fixed element.
      const LIFT = {
        transform: 'none', filter: 'none', 'backdrop-filter': 'none', perspective: 'none',
        contain: 'none', 'will-change': 'auto', 'z-index': '2147483647'
      };
      const saved = new Map();
      let current = null;

      function apply(el, props) {
        const previous = saved.get(el) || [];
        for (const [name, value] of Object.entries(props)) {
          if (!previous.some(p => p[0] === name)) {
            previous.push([name, el.style.getPropertyValue(name), el.style.getPropertyPriority(name)]);
          }
          el.style.setProperty(name, value, 'important');
        }
        saved.set(el, previous);
      }
      function restore() {
        for (const [el, previous] of saved) {
          for (const [name, value, priority] of previous.reverse()) {
            if (value) el.style.setProperty(name, value, priority); else el.style.removeProperty(name);
          }
        }
        saved.clear();
      }
      function parentOf(el) {
        if (el.parentElement) return el.parentElement;
        const root = el.getRootNode();
        return root instanceof ShadowRoot ? root.host : null;
      }
      // Players listen on their own element even when an ancestor (YouTube: <html>) is the one
      // going fullscreen, and real browsers reach them. A bubbling event can't, so every element
      // that subscribes gets its own copy.
      const CHANGE_TYPES = ['fullscreenchange', 'webkitfullscreenchange'];
      const subscribers = new Set();
      const addListener = EventTarget.prototype.addEventListener;
      EventTarget.prototype.addEventListener = function (type, ...rest) {
        if (CHANGE_TYPES.includes(type) && this instanceof Element) subscribers.add(new WeakRef(this));
        return addListener.call(this, type, ...rest);
      };
      // Libraries pick the event name by testing `'on' + name in element` (YouTube's player
      // does); WebKit drops these properties while its own fullscreen is off.
      for (const proto of [Element.prototype, Document.prototype]) {
        for (const type of [...CHANGE_TYPES, 'fullscreenerror', 'webkitfullscreenerror']) {
          const name = 'on' + type;
          if (name in proto) continue;
          const handlers = new WeakMap();
          Object.defineProperty(proto, name, {
            configurable: true, enumerable: true,
            get() { return handlers.get(this) || null; },
            set(fn) {
              const old = handlers.get(this);
              if (old) this.removeEventListener(type, old);
              handlers.delete(this);
              if (typeof fn === 'function') { handlers.set(this, fn); this.addEventListener(type, fn); }
            }
          });
        }
      }

      function fire(el) {
        const target = el && el.isConnected ? el : document;
        for (const type of CHANGE_TYPES) {
          const event = new Event(type, { bubbles: true, composed: true });
          target.dispatchEvent(event);
          const reached = new Set(event.composedPath());
          for (const ref of [...subscribers]) {
            const other = ref.deref();
            if (!other || !other.isConnected) { if (!other) subscribers.delete(ref); continue; }
            if (!reached.has(other)) other.dispatchEvent(new Event(type, { bubbles: false, composed: true }));
          }
        }
        window.dispatchEvent(new Event('resize'));
      }
      function report(on) {
        if (isTop) {
          try { window.webkit.messageHandlers.\(messageName).postMessage(on); } catch (e) {}
        } else {
          window.parent.postMessage({ __notchFullscreen: on }, '*');
        }
      }

      function enter(el) {
        if (!(el instanceof Element)) return Promise.reject(new TypeError('Not an element'));
        if (current === el) return Promise.resolve();
        if (current) leave(false);
        current = el;
        apply(el, FILL);
        // Real fullscreen shows a black backdrop behind a see-through element.
        if (getComputedStyle(el).backgroundColor === 'rgba(0, 0, 0, 0)') apply(el, { background: 'black' });
        for (let p = parentOf(el); p; p = parentOf(p)) apply(p, LIFT);
        apply(document.documentElement, { overflow: 'hidden' });
        if (document.body) apply(document.body, { overflow: 'hidden' });
        report(true);
        fire(el);
        return Promise.resolve();
      }
      function leave(notify = true) {
        if (!current) return Promise.resolve();
        const el = current;
        current = null;
        restore();
        if (el.tagName === 'IFRAME' || el.tagName === 'FRAME') {
          try { el.contentWindow.postMessage({ __notchFullscreenExit: true }, '*'); } catch (e) {}
        }
        if (notify) report(false);
        fire(el);
        return Promise.resolve();
      }

      window.addEventListener('message', event => {
        const data = event.data;
        if (!data || typeof data !== 'object') return;
        if (data.__notchFullscreenExit === true && event.source === window.parent) {
          leave(false);
        } else if (typeof data.__notchFullscreen === 'boolean') {
          const frame = Array.from(document.querySelectorAll('iframe, frame'))
            .find(f => f.contentWindow === event.source);
          if (!frame) return;
          if (data.__notchFullscreen) enter(frame); else if (current === frame) leave();
        }
      });
      document.addEventListener('keydown', event => {
        if (event.key === 'Escape' && current) leave();
      }, true);

      function method(proto, names, fn) {
        for (const name of names) {
          try { Object.defineProperty(proto, name, { value: fn, configurable: true, writable: true }); } catch (e) {}
        }
      }
      function getter(proto, names, fn) {
        for (const name of names) {
          try { Object.defineProperty(proto, name, { get: fn, configurable: true }); } catch (e) {}
        }
      }
      method(Element.prototype, ['requestFullscreen', 'webkitRequestFullscreen', 'webkitRequestFullScreen'],
             function () { return enter(this); });
      method(Document.prototype, ['exitFullscreen', 'webkitExitFullscreen', 'webkitCancelFullScreen'],
             () => leave());
      getter(Document.prototype, ['fullscreenElement', 'webkitFullscreenElement', 'webkitCurrentFullScreenElement'],
             () => current);
      getter(Document.prototype, ['fullscreenEnabled', 'webkitFullscreenEnabled', 'webkitFullScreenKeyboardInputAllowed'],
             () => true);
      getter(Document.prototype, ['fullscreen', 'webkitIsFullScreen'], () => current !== null);
      method(HTMLVideoElement.prototype, ['webkitEnterFullscreen', 'webkitEnterFullScreen'],
             function () { enter(this); });
      method(HTMLVideoElement.prototype, ['webkitExitFullscreen', 'webkitExitFullScreen'], () => { leave(); });
      getter(HTMLVideoElement.prototype, ['webkitSupportsFullscreen'], () => true);
      getter(HTMLVideoElement.prototype, ['webkitDisplayingFullscreen'], function () { return current === this; });
    })();
    """
}
