function markdown(node) {
  if (node.nodeType === Node.TEXT_NODE) return node.data.replaceAll("\u00a0", " ")
  if (node.nodeType !== Node.ELEMENT_NODE) return ""
  if (node.tagName === "BR") return "\n"

  const text = Array.from(node.childNodes, markdown).join("")
  if (["DIV", "P"].includes(node.tagName)) return text === "\n" ? text : "\n" + text

  const markers = {B: "**", STRONG: "**", I: "*", EM: "*"}
  const marker = markers[node.tagName]
  if (!marker || !text.trim()) return text

  return text.replace(/^(\s*)([\s\S]*?\S)(\s*)$/, (_, before, value, after) =>
    before + marker + value + marker + after
  )
}

export const ChatEditor = {
  mounted() {
    this.surface = this.el.querySelector("[data-editor-surface]")
    this.field = this.el.querySelector("textarea")
    this.tools = this.el.querySelector("[data-editor-tools]")
    this.mention = this.el.querySelector("[data-editor-mention]")
    this.events = new AbortController()
    const options = {signal: this.events.signal}

    this.surface.textContent = this.field.value
    this.field.required = false
    this.el.querySelector("[data-editor-fallback]").hidden = true
    this.surface.hidden = false
    this.tools.hidden = false

    this.surface.addEventListener("input", () => this.sync(), options)
    this.surface.addEventListener("paste", (event) => {
      event.preventDefault()
      document.execCommand("insertText", false, event.clipboardData.getData("text/plain"))
    }, options)
    this.surface.addEventListener("drop", (event) => event.preventDefault(), options)
    this.surface.addEventListener("keydown", (event) => {
      if (event.key === "Enter" && (event.metaKey || event.ctrlKey) && !event.isComposing) {
        event.preventDefault()
        const form = this.field.form
        const send = form?.querySelector('button[type="submit"]:not(:disabled)')
        if (send && !event.repeat) {
          this.sync()
          form.requestSubmit(send)
        }
      } else if (event.key === "Tab" && !event.shiftKey && !this.mention.hidden) {
        event.preventDefault()
        this.insertMention()
      }
    }, options)

    this.handleEvent("chat:starter", ({editor, text}) => {
      if (editor !== this.el.id) return

      const acceptsStarter = !this.field.value.trim() || this.field.value === this.starter
      this.surface.focus()
      if (!acceptsStarter) return

      this.surface.textContent = text
      const range = document.createRange()
      range.selectNodeContents(this.surface)
      range.collapse(false)
      this.select(range)
      this.starter = text
      this.sync()
    })

    this.tools.addEventListener("mousedown", (event) => {
      if (event.target.closest("button")) event.preventDefault()
    }, options)
    this.tools.addEventListener("click", (event) => {
      const button = event.target.closest("button")
      if (button === this.mention) this.insertMention()
      if (button?.dataset.editorCommand) this.format(button.dataset.editorCommand)
    }, options)
    document.addEventListener("selectionchange", () => this.updateSelection(), options)
    this.updated()
  },

  updated() {
    if (this.el.dataset.operator) {
      this.surface.setAttribute("aria-describedby", this.el.dataset.hintId)
      this.mention.textContent = `Mention ${this.el.dataset.operator} (@op)`
    } else {
      this.surface.removeAttribute("aria-describedby")
    }
    this.updateSelection()
  },

  destroyed() {
    this.events.abort()
  },

  sync() {
    const text = Array.from(this.surface.childNodes, markdown).join("").replace(/^\n+|\n+$/g, "")
    if (this.field.value !== text) {
      this.field.value = text
      this.field.dispatchEvent(new Event("input", {bubbles: true}))
    }
    this.updateSelection()
  },

  updateSelection() {
    const selection = window.getSelection()
    const range = selection.rangeCount ? selection.getRangeAt(0) : null
    if (range && this.surface.contains(range.commonAncestorContainer)) {
      this.range = range.cloneRange()
    }
    if (!this.tools.contains(document.activeElement)) {
      this.mention.hidden = !this.mentionRange()
    }
  },

  mentionRange() {
    if (!this.el.dataset.operator || !this.range?.collapsed ||
        document.activeElement !== this.surface && !this.tools.contains(document.activeElement)) return null

    const {startContainer, startOffset} = this.range
    if (startContainer.nodeType !== Node.TEXT_NODE) return null

    const token = startContainer.data.slice(0, startOffset).match(/(?:^|[^\p{L}\p{M}\p{N}_@.\-])(@(?:o(?:p)?)?)$/iu)
    if (!token) return null

    const replacement = this.range.cloneRange()
    replacement.setStart(startContainer, startOffset - token[1].length)
    return replacement
  },

  select(range) {
    this.surface.focus()
    if (!range || !this.surface.contains(range.commonAncestorContainer)) return
    const selection = window.getSelection()
    selection.removeAllRanges()
    selection.addRange(range)
  },

  insertMention() {
    const range = this.mentionRange()
    if (!range) return
    this.select(range)
    document.execCommand("insertText", false, "@op ")
    this.sync()
  },

  format(command) {
    this.select(this.range)
    document.execCommand(command)
    this.sync()
  },
}
