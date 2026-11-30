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
          if (typing(e.target)) return;
          self.pushEvent("key", { key: e.key });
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
