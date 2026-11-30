(function () {
  var typing = function (t) {
    if (t && t.tagName === "INPUT" && (t.type === "checkbox" || t.type === "radio")) return false;
    return t && ["INPUT", "TEXTAREA", "SELECT"].indexOf(t.tagName) !== -1;
  };

  var Hooks = {
    Keys: {
      mounted: function () {
        var self = this;
        this.handler = function (e) {
          if (e.repeat || e.ctrlKey || e.metaKey || e.altKey) return;
          if (typing(e.target)) {
            // Escape leaves the text field so the hotkeys work again.
            if (e.key === "Escape") document.activeElement.blur();
            return;
          }
          if (e.key === "/") {
            var q = document.querySelector("input[name=q]");
            if (q) q.focus();
            e.preventDefault();
            return;
          }
          // data-item is the item on screen now; the server drops stale keys.
          var payload = { key: e.key };
          if (self.el.dataset.item !== undefined) payload.item = self.el.dataset.item;
          self.pushEvent("key", payload);
        };
        window.addEventListener("keydown", this.handler);
      },
      destroyed: function () {
        window.removeEventListener("keydown", this.handler);
      },
    },
    Audio: {
      mounted: function () {
        var audio = this.el;
        this.handler = function (e) {
          if (typing(e.target)) return;
          if (e.key === " ") {
            audio.paused ? audio.play() : audio.pause();
          } else if (e.key === ",") {
            audio.currentTime = Math.max(0, audio.currentTime - 5);
          } else if (e.key === ".") {
            audio.currentTime += 5;
          } else {
            return;
          }
          e.preventDefault();
        };
        window.addEventListener("keydown", this.handler);
      },
      destroyed: function () {
        window.removeEventListener("keydown", this.handler);
      },
    },
  };

  var token = document.querySelector("meta[name='csrf-token']").getAttribute("content");
  var liveSocket = new window.LiveView.LiveSocket("/live", window.Phoenix.Socket, {
    params: { _csrf_token: token },
    hooks: Hooks,
  });
  liveSocket.connect();
  window.liveSocket = liveSocket;
})();
