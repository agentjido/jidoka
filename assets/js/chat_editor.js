import {ChatDictation} from "./chat_dictation.js"
import {ChatSuggestions} from "./chat_suggestions.js"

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
    this.events = new AbortController()
    const options = {signal: this.events.signal}

    this.surface.textContent = this.field.value
    this.field.required = false
    this.el.querySelector("[data-editor-fallback]").hidden = true
    this.surface.hidden = false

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
        const send = form?.querySelector('[data-composer-send]:not(:disabled)')
        if (send && !event.repeat) {
          this.sync()
          form.requestSubmit(send)
        }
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
      if (button?.dataset.editorCommand) this.format(button.dataset.editorCommand)
    }, options)
    document.addEventListener("selectionchange", () => this.updateSelection(), options)
    this.updated()
  },

  updated() {
    if (this.el.dataset.hintId) {
      this.surface.setAttribute("aria-describedby", this.el.dataset.hintId)
    } else {
      this.surface.removeAttribute("aria-describedby")
    }

    const form = this.field.form
    const popup = form?.querySelector("[data-composer-suggestions]")
    if (!this.suggestions && popup) this.suggestions = new ChatSuggestions(this, popup, this.events.signal)
    this.suggestions?.updateChip()
    this.suggestions?.update()

    if (!this.dictation && form?.querySelector("[data-dictation-mic]")) {
      this.dictation = new ChatDictation(this, this.events.signal)
    }
    this.dictation?.update()
    this.updateSelection()
  },

  disconnected() {
    this.suggestions?.close()
    this.dictation?.reset()
  },

  destroyed() {
    this.dictation?.reset()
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
    const range = selection?.rangeCount ? selection.getRangeAt(0) : null
    const inEditor = range && this.surface.contains(range.commonAncestorContainer)
    if (inEditor) this.range = range.cloneRange()

    if (!this.tools.contains(document.activeElement)) {
      this.tools.hidden = !inEditor || range.collapsed
    }
  },

  select(range) {
    this.surface.focus()
    if (!range || !this.surface.contains(range.commonAncestorContainer)) return
    const selection = window.getSelection()
    selection.removeAllRanges()
    selection.addRange(range)
  },

  endRange() {
    const range = document.createRange()
    range.selectNodeContents(this.surface)
    range.collapse(false)
    return range
  },

  insertTranscript(text, recording) {
    const unchanged = this.field.value === recording.draftText
    const valid = recording.cursor && this.surface.contains(recording.cursor.startContainer)
    const range = unchanged && valid ? recording.cursor : this.endRange()
    const before = range.cloneRange()
    before.setStart(this.surface, 0)
    const after = range.cloneRange()
    after.setEnd(this.surface, this.surface.childNodes.length)
    const leadingSpace = /\S$/.test(before.toString()) ? " " : ""
    const trailingSpace = /^[\p{L}\p{N}]/u.test(after.toString()) ? " " : ""
    this.select(range)
    document.execCommand("insertText", false, leadingSpace + text + trailingSpace)
    this.sync()
  },

  format(command) {
    this.select(this.range)
    document.execCommand(command)
    this.sync()
  },
}
