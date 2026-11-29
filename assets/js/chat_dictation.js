const formats = [
  ["audio/webm;codecs=opus", "webm"],
  ["audio/mp4", "mp4"],
]
let disclosedProvider

export class ChatDictation {
  constructor(editor, signal) {
    this.editor = editor
    this.form = editor.field.form
    this.controls = this.form.querySelector("[data-dictation-controls]")
    this.stop = this.form.querySelector("[data-dictation-stop]")
    this.cancel = this.form.querySelector("[data-dictation-cancel]")
    this.meter = this.form.querySelector("[data-dictation-meter]")
    this.clock = this.form.querySelector("[data-dictation-time]")
    this.status = this.form.querySelector("[data-dictation-status]")
    this.notice = this.form.querySelector("[data-dictation-notice]")
    this.message = this.form.querySelector("[data-dictation-message]")
    this.confirm = this.form.querySelector("[data-dictation-confirm]")
    this.retry = this.form.querySelector("[data-dictation-retry]")
    this.discard = this.form.querySelector("[data-dictation-discard]")
    this.phase = "idle"
    const options = {signal}

    this.form.addEventListener("click", event => {
      if (event.target.closest("[data-dictation-mic]")) this.request()
    }, options)
    this.confirm.addEventListener("click", () => this.record(), options)
    this.stop.addEventListener("click", () => this.stopRecording(), options)
    this.cancel.addEventListener("click", () => this.dismiss(), options)
    this.discard.addEventListener("click", () => this.dismiss(), options)
    this.retry.addEventListener("click", () => this.upload(this.recording), options)
    this.form.addEventListener("submit", event => {
      if (!this.busy()) return
      event.preventDefault()
      event.stopImmediatePropagation()
    }, {capture: true, signal})
    this.editor.handleEvent("dictation:result", result => this.result(result))
  }

  mic() {
    return this.form.querySelector("[data-dictation-mic]")
  }

  busy() {
    return ["permission", "recording", "transcribing"].includes(this.phase)
  }

  update() {
    const busy = this.busy()
    const recording = this.phase === "recording"
    const mic = this.mic()
    const send = this.form.querySelector("[data-composer-send]")
    if (mic) mic.hidden = busy
    if (send) send.disabled = busy
    this.controls.hidden = !busy
    this.cancel.setAttribute("aria-label", recording ? "Cancel recording" : "Cancel dictation")
    this.stop.hidden = !recording
    this.meter.hidden = !recording
    this.clock.hidden = !recording
    if (this.status.textContent !== this.statusText) {
      this.status.textContent = this.statusText || ""
    }
    this.status.dataset.recording = String(recording)
    this.notice.hidden = !["consent", "error"].includes(this.phase)
    this.confirm.hidden = this.phase !== "consent"
    this.retry.hidden = this.phase !== "error" || !this.recording?.blob
    this.discard.textContent = this.recording?.blob ? "Discard" : "Dismiss"
  }

  request() {
    const mic = this.mic()
    if (!mic || this.busy()) return
    if (!navigator.mediaDevices?.getUserMedia || typeof MediaRecorder === "undefined") {
      this.fail("This browser cannot record audio. You can still type a message.")
      return
    }

    const format = formats.find(([type]) => MediaRecorder.isTypeSupported(type))
    if (!format) {
      this.fail("This browser cannot record in a format that Jidoka supports.")
      return
    }

    this.reset()
    const cursor = this.editor.range?.cloneRange()
    cursor?.collapse(false)
    this.recording = {
      model: mic.dataset.model,
      provider: mic.dataset.provider,
      limit: Number(mic.dataset.durationMs),
      maxBytes: Number(mic.dataset.maxBytes),
      draft: this.editor.field.form.querySelector('input[name="post[retry]"]').value,
      draftText: this.editor.field.value,
      cursor,
      format,
    }
    if (disclosedProvider === this.recording.provider) {
      this.record()
    } else {
      this.phase = "consent"
      this.message.textContent = `When you stop, Jidoka sends this recording to ${this.recording.provider} for transcription.`
      this.update()
      this.confirm.focus()
    }
  }

  async record() {
    const recording = this.recording
    if (!recording) return
    disclosedProvider = recording.provider
    this.phase = "permission"
    this.statusText = "Waiting for microphone access…"
    this.update()
    this.cancel.focus()

    try {
      try {
        recording.audio = new AudioContext()
        recording.audio.resume().catch(() => {})
      } catch {
        // The timer and static dashes still indicate an active recording.
      }
      const stream = await navigator.mediaDevices.getUserMedia({audio: true})
      if (this.recording !== recording) {
        stream.getTracks().forEach(track => track.stop())
        return
      }

      recording.stream = stream
      const [mimeType] = recording.format
      const recorder = new MediaRecorder(stream, {mimeType})
      recording.recorder = recorder
      recording.chunks = []
      recorder.addEventListener("dataavailable", event => {
        if (this.recording === recording && event.data.size > 0) recording.chunks.push(event.data)
      })
      recorder.addEventListener("stop", () => {
        if (this.recording !== recording) return
        recording.blob = new Blob(recording.chunks, {type: mimeType.split(";")[0]})
        recording.chunks = []
        this.upload(recording)
      }, {once: true})
      recorder.addEventListener("error", () => {
        if (this.recording === recording) this.fail("The browser could not record audio.")
      }, {once: true})
      stream.getAudioTracks().forEach(track => track.addEventListener("ended", () => {
        if (this.recording === recording && this.phase === "recording") {
          this.fail("The microphone disconnected. Check the device and try again.")
        }
      }, {once: true}))

      recorder.start()
      recording.startedAt = performance.now()
      this.phase = "recording"
      this.statusText = "Recording"
      this.clock.textContent = "0:00"
      this.update()
      this.startMeter(recording)
      recording.durationTimer = setTimeout(() => this.stopRecording(), recording.limit)
    } catch (error) {
      if (this.recording !== recording) return
      const message = error.name === "NotAllowedError"
        ? "Microphone access was denied. Allow access in your browser and try again."
        : "Jidoka could not open the microphone. Check the device and try again."
      this.fail(message)
    }
  }

  stopRecording() {
    if (this.phase !== "recording") return
    const recording = this.recording
    recording.duration = Math.min(recording.limit, Math.round(performance.now() - recording.startedAt))
    this.phase = "transcribing"
    this.statusText = "Preparing recording…"
    this.update()
    this.cancel.focus()
    recording.recorder.stop()
    this.release(recording)
  }

  upload(recording) {
    if (!recording?.blob?.size || !recording.duration) {
      this.fail("The recording is empty. Try recording again.")
      return
    }
    if (recording.blob.size > recording.maxBytes) {
      recording.blob = null
      this.fail("The recording is too large. Try a shorter recording.")
      return
    }

    const id = crypto.randomUUID()
    recording.id = id
    this.phase = "transcribing"
    this.statusText = "Transcribing…"
    this.update()
    this.cancel.focus()
    recording.requestTimer = setTimeout(() => {
      if (this.recording !== recording || recording.id !== id) return
      this.cancelRequest(recording)
      this.fail("Transcription took too long.")
    }, 45_000)

    this.editor.pushEvent("begin-dictation", {
      id,
      model: recording.model,
      draft: recording.draft,
      duration: recording.duration,
    }, reply => {
      if (this.recording !== recording || recording.id !== id) return
      if (!reply.accepted) {
        recording.blob = null
        this.fail("Dictation is unavailable. Check the transcription model in Settings.")
        return
      }
      const [, extension] = recording.format
      const file = new File([recording.blob], `${id}.${extension}`, {type: recording.blob.type})
      this.editor.upload("dictation", [file])
    })
  }

  result({id, draft, text, error}) {
    const recording = this.recording
    if (!recording || id !== recording.id || draft !== recording.draft) return

    if (error) {
      this.fail(error)
    } else if (typeof text === "string") {
      this.reset()
      this.editor.insertTranscript(text, recording)
    }
  }

  startMeter(recording) {
    const context = this.meter.getContext("2d")
    if (!context) return
    const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)")
    const levels = Array(72).fill(0)
    const samples = new Float32Array(512)
    const color = getComputedStyle(this.meter).color

    if (recording.audio) {
      recording.analyser = recording.audio.createAnalyser()
      recording.analyser.fftSize = samples.length
      const source = recording.audio.createMediaStreamSource(recording.stream)
      source.connect(recording.analyser)
    }

    let lastSample = -Infinity
    const draw = now => {
      if (this.phase !== "recording" || this.recording !== recording) return
      recording.frame = requestAnimationFrame(draw)
      if (now - lastSample < 33) return
      lastSample = now
      const elapsed = Math.max(0, Math.floor((now - recording.startedAt) / 1000))
      const time = `${Math.floor(elapsed / 60)}:${String(elapsed % 60).padStart(2, "0")}`
      if (this.clock.textContent !== time) this.clock.textContent = time

      if (!reducedMotion.matches && recording.analyser) {
        recording.analyser.getFloatTimeDomainData(samples)
        const rms = Math.sqrt(samples.reduce((sum, value) => sum + value * value, 0) / samples.length)
        levels.shift()
        levels.push(Math.min(Math.sqrt(Math.max(rms - 0.006, 0)) * 2.05, 1))
      }

      const {width, height} = this.meter
      const step = width / levels.length
      context.clearRect(0, 0, width, height)
      context.fillStyle = color
      levels.forEach((level, index) => {
        const strength = reducedMotion.matches ? 0 : level
        const bar = 2 + strength * (height - 4)
        context.globalAlpha = 0.4 + strength * 0.6
        context.fillRect(index * step + 1, (height - bar) / 2, step - 3, bar)
      })
    }
    recording.frame = requestAnimationFrame(draw)
  }

  release(recording) {
    if (!recording) return
    clearTimeout(recording.durationTimer)
    cancelAnimationFrame(recording.frame)
    recording.stream?.getTracks().forEach(track => track.stop())
    if (recording.audio?.state !== "closed") recording.audio?.close().catch(() => {})
    recording.stream = null
    recording.audio = null
    recording.analyser = null
  }

  fail(message) {
    const recording = this.recording
    this.phase = "error"
    if (recording) {
      clearTimeout(recording.requestTimer)
      recording.id = null
      this.release(recording)
      if (!recording.blob?.size) this.recording = null
    }
    this.message.textContent = message
    this.update()
    const action = this.retry.hidden ? this.discard : this.retry
    action.focus()
  }

  cancelRequest(recording) {
    if (recording?.id) this.editor.pushEvent("cancel-dictation", {id: recording.id}, () => {})
  }

  dismiss() {
    this.cancelRequest(this.recording)
    this.reset()
    this.mic()?.focus()
  }

  reset() {
    const recording = this.recording
    this.recording = null
    this.phase = "idle"
    this.statusText = ""
    if (recording) {
      clearTimeout(recording.requestTimer)
      if (recording.recorder?.state === "recording") recording.recorder.stop()
      this.release(recording)
    }
    this.update()
  }
}
