export class ChatMentions {
  constructor(editor, signal) {
    this.editor = editor
    this.surface = editor.surface
    this.form = editor.field.form
    this.button = this.form.querySelector("[data-mention-open]")
    this.select = this.form.querySelector("[data-mention-select]")
    this.picker = this.form.querySelector("[data-mention-picker]")
    this.chip = this.form.querySelector("[data-mention-chip]")
    this.search = this.picker.querySelector("[data-mention-search]")
    this.results = this.picker.querySelector("[data-mention-results]")
    this.empty = this.picker.querySelector("[data-mention-empty]")
    this.button.hidden = false
    this.button.setAttribute("aria-controls", this.search.id)
    const options = {signal}

    this.button.addEventListener("click", () => {
      if (this.picker.hidden) {
        this.open("", null)
        this.search.focus()
      } else {
        this.close()
      }
    }, options)
    this.chip.addEventListener("click", () => {
      this.choose("")
      this.button.focus()
    }, options)
    this.surface.addEventListener("input", event => {
      if (event.isComposing) return
      const token = this.tokenAtCursor()
      if (token) this.open(token.query, token.range)
      else this.close()
    }, options)
    this.search.addEventListener("input", event => {
      event.stopPropagation()
      this.filter(this.search.value)
    }, options)
    this.results.addEventListener("click", event => {
      const choice = event.target.closest("[data-agent-id]")
      if (choice) this.choose(choice.dataset.agentId)
    }, options)
    this.form.addEventListener("keydown", event => this.keydown(event), options)
    this.form.addEventListener("focusout", event => {
      const next = event.relatedTarget
      if (next !== this.surface && next !== this.button && !this.picker.contains(next)) this.close()
    }, options)
    this.updateChip()
  }

  tokenAtCursor() {
    const selection = window.getSelection()
    if (!selection?.isCollapsed || selection.rangeCount === 0) return null
    const range = selection.getRangeAt(0)
    const {startContainer, startOffset} = range
    if (startContainer.nodeType !== Node.TEXT_NODE || !this.surface.contains(startContainer)) return null
    const prefix = startContainer.data.slice(0, startOffset)
    const match = prefix.match(/(?:^|[^\p{L}\p{M}\p{N}_@.\-])(@[\p{L}\p{M}\p{N}_\-]*)$/u)
    if (!match) return null

    const replacement = range.cloneRange()
    replacement.setStart(startContainer, startOffset - match[1].length)
    return {query: match[1].slice(1), range: replacement}
  }

  open(query, range) {
    this.range = range
    this.search.value = query
    this.picker.hidden = false
    this.button.setAttribute("aria-expanded", "true")
    this.filter(query)
  }

  close() {
    this.range = null
    this.picker.hidden = true
    this.button.setAttribute("aria-expanded", "false")
  }

  filter(query) {
    const search = query.trim().toLocaleLowerCase()
    const operator = this.editor.el.dataset.operator
    const matching = Array.from(this.select.options).filter(option =>
      option.value && (option.textContent.trim().toLocaleLowerCase().includes(search) ||
        (option.textContent.trim() === operator && ["o", "op"].includes(search)))
    )

    this.results.replaceChildren(...matching.map(option => {
      const button = document.createElement("button")
      button.type = "button"
      button.dataset.agentId = option.value
      button.textContent = option.textContent.trim()
      return button
    }))
    this.empty.hidden = matching.length !== 0
  }

  choose(value) {
    const range = this.range
    this.select.value = value
    this.close()
    if (range && this.surface.contains(range.commonAncestorContainer)) {
      this.editor.select(range)
      range.deleteContents()
      range.collapse(true)
      this.editor.select(range)
      this.editor.sync()
    } else if (value) {
      this.surface.focus()
    }

    this.updateChip()
    this.select.dispatchEvent(new Event("input", {bubbles: true}))
  }

  updateChip() {
    const option = this.select.selectedOptions[0]
    this.chip.hidden = !option?.value
    if (this.chip.hidden) return
    const name = option.textContent.trim()
    this.chip.querySelector("[data-mention-name]").textContent = name
    this.chip.setAttribute("aria-label", `Remove mention of ${name}`)
  }

  keydown(event) {
    if (this.picker.hidden || event.isComposing || event.metaKey || event.ctrlKey) return
    const target = event.target
    if (target !== this.surface && target !== this.button && !this.picker.contains(target)) return

    if (event.key === "Escape") {
      event.preventDefault()
      const source = this.range ? this.surface : this.button
      this.close()
      source.focus()
      return
    }

    const choices = Array.from(this.results.children)
    if (choices.length === 0) return
    const index = choices.indexOf(target)

    if (event.key === "ArrowDown") {
      event.preventDefault()
      choices[(index + 1) % choices.length].focus()
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      if (index <= 0) this.search.focus()
      else choices[index - 1].focus()
    } else if (event.key === "Enter" && index < 0 && target !== this.button) {
      event.preventDefault()
      this.choose(choices[0].dataset.agentId)
    } else if (event.key === "Tab" && !event.shiftKey && target === this.surface && this.range) {
      event.preventDefault()
      choices[0].focus()
    }
  }
}
