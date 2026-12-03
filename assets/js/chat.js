window.addEventListener("jidoka:copy-code", async (event) => {
  const block = event.target.closest("[data-chat-code]")
  const code = block?.querySelector("pre code")
  const status = block?.querySelector("[role=status]")
  if (!code || !status) return

  const lines = Array.from(code.querySelectorAll(".l-line"))
  const source = lines.length ? lines.map((line) => line.textContent).join("\n") : code.textContent

  try {
    await navigator.clipboard.writeText(source)
    status.textContent = "Copied"
  } catch {
    status.textContent = "Could not copy"
  }
})

window.addEventListener("phx:chat:test-focus", ({detail: {id}}) => {
  const result = document.getElementById(id)
  if (!result) return

  result.focus({preventScroll: true})
  result.scrollIntoView({block: "nearest"})
})

export const ChatScroll = {
  mounted() {
    this.scope = this.el.dataset.chatScope
    this.follow = true
    this.scrollToEnd()
    this.handleEvent("chat:updated", ({room_id}) => {
      if (this.follow && room_id === this.el.dataset.roomId) this.scrollToEnd()
    })
  },

  beforeUpdate() {
    if (!this.el.clientHeight) return
    this.follow = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight <= 32
  },

  updated() {
    const scope = this.el.dataset.chatScope
    if (this.scope !== scope) {
      this.scope = scope
      this.follow = true
    }
    if (this.follow && this.el.clientHeight) this.scrollToEnd()
  },

  scrollToEnd() {
    this.el.scrollTop = this.el.scrollHeight
  },
}
