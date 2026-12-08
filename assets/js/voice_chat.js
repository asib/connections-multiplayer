// The browser's side of voice chat. ConnectionsMultiplayerWeb.VoiceChatComponent
// relays signaling between this hook and the player's
// ConnectionsMultiplayerWeb.VoiceChat.Peer on the server, which forwards
// audio between the players in a game.
//
// The server makes every offer and this hook only answers. Each offer names
// the transceiver (by its mid) that should carry the microphone; every other
// transceiver brings in another player's audio.
//
// Each time the hook connects, it picks a new session id and sends it with
// every event. The server tags what it pushes with the same id, so both sides
// can drop messages left over from an earlier connection.

// How long to wait before each attempt to reconnect. After the last one, the
// hook gives up and leaves voice chat.
const RECONNECT_DELAYS_MS = [500, 1000, 2000, 4000, 8000];

function newSessionId() {
  if (window.crypto?.randomUUID) return window.crypto.randomUUID();
  return `${Date.now()}-${Math.random().toString(36).slice(2)}`;
}

export function createVoiceChatHook({ iceServers }) {
  return {
    mounted() {
      // Whether the player wants to be in voice chat, even while reconnecting.
      this.wantsVoice = false;
      this.microphone = null;
      this.pc = null;
      this.session = null;
      this.signaling = Promise.resolve();
      this.reconnectAttempts = 0;
      this.reconnectTimer = null;
      this.audio = this.el.querySelector("#voice-chat-audio");

      // The LiveView re-renders the buttons, so listen on the hook's element.
      this.onClick = (event) => {
        const button = event.target.closest("[data-voice-chat-action]");
        if (button === null) return;

        switch (button.dataset.voiceChatAction) {
          case "join":
            this.join();
            break;
          case "leave":
            this.leave();
            break;
          case "mute":
            this.toggleMute();
            break;
        }
      };
      this.el.addEventListener("click", this.onClick);

      this.handleEvent("voice-chat:offer", ({ session, offer }) => {
        if (session === this.session) this.signal((pc) => this.answer(pc, offer));
      });

      this.handleEvent("voice-chat:ice", ({ session, candidate }) => {
        if (session !== this.session) return;

        this.signal((pc) =>
          pc.addIceCandidate(candidate).catch((error) => {
            console.warn("Voice chat: ignoring ICE candidate", error);
          }),
        );
      });

      this.handleEvent("voice-chat:ended", ({ session, reason }) => {
        if (session === this.session) this.reconnect(reason);
      });
    },

    // The hook goes when the player leaves the game's page. The server stops
    // the player's peer along with the game's LiveView, so there's nothing to
    // tell it.
    destroyed() {
      // LiveView can mount a new hook on the same element, which mustn't
      // share its clicks with this one.
      this.el.removeEventListener("click", this.onClick);
      this.leave({ notifyServer: false });
    },

    // When the socket drops, the game's LiveView stops on the server, and the
    // player's peer stops with it.
    disconnected() {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
      this.closeConnection();
    },

    // The game's LiveView starts afresh after reconnecting, so join it again,
    // with the full set of reconnection attempts for the new peer.
    reconnected() {
      if (!this.wantsVoice) return;

      this.reconnectAttempts = 0;
      this.connect();
    },

    // Sends an event to this hook's component. LiveView rejects the push while
    // the socket is disconnected, and the hook joins again once it reconnects.
    push(event, payload) {
      this.pushEventTo(this.el, event, payload)?.catch?.((error) => {
        console.warn(`Voice chat: couldn't send ${event}`, error);
      });
    },

    async join() {
      if (this.wantsVoice) return;

      if (!navigator.mediaDevices?.getUserMedia || !window.RTCPeerConnection) {
        this.push("error", { reason: "unsupported" });
        return;
      }

      this.wantsVoice = true;

      let microphone;
      try {
        microphone = await navigator.mediaDevices.getUserMedia({ audio: true });
      } catch (error) {
        console.warn("Voice chat: couldn't get the microphone", error);
        this.wantsVoice = false;
        this.push("error", { reason: "microphone" });
        return;
      }

      // The player may have left the page while the browser asked for the
      // microphone.
      if (!this.wantsVoice) {
        microphone.getTracks().forEach((track) => track.stop());
        return;
      }

      // A microphone that's unplugged, or that the system takes away, ends its
      // track for good, so the player can only carry on by joining again.
      microphone.getAudioTracks()[0]?.addEventListener("ended", () => {
        if (this.microphone !== microphone) return;
        this.leave();
        this.push("error", { reason: "microphone" });
      });

      this.microphone = microphone;
      this.reconnectAttempts = 0;
      this.connect();
    },

    leave({ notifyServer = true } = {}) {
      this.wantsVoice = false;
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
      this.closeConnection();

      this.microphone?.getTracks().forEach((track) => track.stop());
      this.microphone = null;

      if (notifyServer) this.push("leave", {});
    },

    connect() {
      this.closeConnection();

      const session = newSessionId();
      const pc = new RTCPeerConnection({ iceServers });
      this.session = session;
      this.pc = pc;
      this.signaling = Promise.resolve();

      pc.onicecandidate = ({ candidate }) => {
        // A missing or empty candidate only marks the end of gathering, which
        // the server doesn't need.
        if (pc === this.pc && candidate?.candidate) {
          this.push("ice", { session, candidate: candidate.toJSON() });
        }
      };

      pc.ontrack = ({ track, streams }) => this.playRemoteAudio(track, streams[0]);

      pc.onconnectionstatechange = () => {
        if (pc !== this.pc) return;

        if (pc.connectionState === "connected") {
          this.reconnectAttempts = 0;
        } else if (pc.connectionState === "failed") {
          this.reconnect("connection_failed");
        }
      };

      const muted = this.microphone?.getAudioTracks()[0]?.enabled === false;
      this.push("join", { session, muted });
    },

    // Drops the current connection and, after a delay, connects again with a
    // new session. Joining again makes the server replace the player's peer.
    reconnect(reason) {
      this.closeConnection();
      if (!this.wantsVoice) return;

      if (this.reconnectAttempts >= RECONNECT_DELAYS_MS.length) {
        console.error(`Voice chat: giving up after ${reason}`);
        this.leave();
        this.push("error", { reason });
        return;
      }

      const delay = RECONNECT_DELAYS_MS[this.reconnectAttempts];
      this.reconnectAttempts += 1;
      console.warn(`Voice chat: reconnecting in ${delay}ms after ${reason}`);

      this.reconnectTimer = setTimeout(() => {
        this.reconnectTimer = null;
        if (this.wantsVoice) this.connect();
      }, delay);
    },

    closeConnection() {
      this.session = null;

      if (this.pc !== null) {
        this.pc.close();
        this.pc = null;
      }

      this.audio.replaceChildren();
    },

    // Runs signaling steps one at a time, in the order the server sent them.
    // Otherwise an ICE candidate could arrive while the browser is still
    // applying the offer it belongs to.
    signal(step) {
      const pc = this.pc;

      this.signaling = this.signaling
        .then(() => (pc === this.pc ? step(pc) : undefined))
        .catch((error) => {
          // A step still running when the hook closed its connection fails,
          // as expected, on the closed connection.
          if (pc !== this.pc) return;

          console.error("Voice chat: signaling failed", error);
          this.reconnect("signaling_failed");
        });
    },

    async answer(pc, { mic_mid: micMid, ...offer }) {
      await pc.setRemoteDescription(offer);

      const microphone = this.microphone?.getAudioTracks()[0];
      const transceiver = pc.getTransceivers().find((t) => t.mid === micMid);

      if (microphone && transceiver && transceiver.sender.track !== microphone) {
        transceiver.direction = "sendonly";
        await transceiver.sender.replaceTrack(microphone);
      }

      await pc.setLocalDescription(await pc.createAnswer());

      if (pc === this.pc) {
        this.push("answer", {
          session: this.session,
          answer: pc.localDescription.toJSON(),
        });
      }
    },

    toggleMute() {
      const microphone = this.microphone?.getAudioTracks()[0];
      if (!microphone) return;

      microphone.enabled = !microphone.enabled;
      this.push("mute", { muted: !microphone.enabled });
    },

    playRemoteAudio(track, stream) {
      const element = document.createElement("audio");
      element.autoplay = true;
      element.setAttribute("playsinline", "");
      element.srcObject = stream ?? new MediaStream([track]);
      this.audio.appendChild(element);

      element.play().catch((error) => {
        console.warn("Voice chat: couldn't play another player's audio", error);
      });

      const remove = () => element.remove();
      track.addEventListener("ended", remove);

      // When another player leaves, the server stops sending their track,
      // which takes the track out of its stream.
      element.srcObject.addEventListener("removetrack", (event) => {
        if (event.track === track) remove();
      });
    },
  };
}
