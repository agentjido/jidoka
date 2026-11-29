const headings = {"/": "Chat commands", "$": "Operator skills", "@": "Room Agents"}
const commands = [
  {name: "attach", description: "Attach files or images", selector: ".chat-attachment-input"},
  {name: "dictate", description: "Start dictation", selector: "[data-dictation-mic]"},
]

export class ChatSuggestions {
  constructor(editor, popup, signal) {
    this.editor = editor
    this.surface = editor.surface
    this.form = editor.field.form
    this.popup = popup
    this.list = popup.querySelector("[role=listbox]")
    this.title = popup.querySelector("[data-suggestions-title]")
    const options = {signal}

    this.surface.setAttribute("aria-autocomplete", "list")
    this.surface.setAttribute("aria-controls", this.list.id)
    this.surface.addEventListener("input", event => {
      if (!event.isComposing) this.refresh()
    }, options)
    this.surface.addEventListener("click", () => this.refresh(), options)
    this.surface.addEventListener("compositionstart", () => this.close(), options)
    this.surface.addEventListener("compositionend", () => this.refresh(), options)
    this.surface.addEventListener("keydown", event => this.keydown(event), options)
    this.surface.addEventListener("blur", () => this.close(), options)
    document.addEventListener("selectionchange", () => this.update(), options)

    // Keep DOM focus and the insertion point in the editor during pointer selection.
    this.list.addEventListener("mousedown", event => event.preventDefault(), options)
    this.list.addEventListener("click", event => {
      const option = event.target.closest("[data-suggestion-index]")
      if (option) this.choose(Number(option.dataset.suggestionIndex))
    }, options)
    this.form.addEventListener("click", event => {
      if (!event.target.closest("[data-mention-chip]")) return
      this.setMention("")
      this.surface.focus()
    }, options)
    this.updateChip()
  }

  update() {
    if (this.token) this.refresh()
  }

  tokenAtCursor() {
    const selection = window.getSelection()
    if (document.activeElement !== this.surface || !selection?.isCollapsed || !selection.rangeCount) return null
    const range = selection.getRangeAt(0)
    const {startContainer: node, startOffset} = range
    if (node.nodeType !== Node.TEXT_NODE || !this.surface.contains(node)) return null
    const match = node.data.slice(0, startOffset).match(/(?:^|[\s([{"'“‘])([/@$])([\p{L}\p{M}\p{N}_-]*)$/u)
    if (!match) return null

    const [, trigger, query] = match
    const suffix = node.data.slice(startOffset).match(/^[\p{L}\p{M}\p{N}_-]*/u)[0]
    const replacement = range.cloneRange()
    replacement.setStart(node, startOffset - query.length - 1)
    replacement.setEnd(node, startOffset + suffix.length)
    return {trigger, query, range: replacement}
  }

  candidates(trigger) {
    if (trigger === "/") {
      return commands.flatMap(command => {
        const control = this.form.querySelector(command.selector)
        return control && !control.disabled && control.getClientRects().length ? [{...command, control}] : []
      })
    }

    if (trigger === "$") return JSON.parse(this.popup.dataset.skills)

    const select = this.form.querySelector("[data-mention-select]")
    return Array.from(select?.options ?? []).filter(option => option.value).map(option => ({
      value: option.value,
      name: option.textContent.trim(),
      alias: option.value === "operator" ? "op" : option.value,
    }))
  }

  refresh() {
    const token = this.tokenAtCursor()
    if (!token) return this.close()
    const query = token.query.toLocaleLowerCase()
    const matches = this.candidates(token.trigger).filter(choice =>
      [choice.name, choice.alias].some(name => name?.toLocaleLowerCase().includes(query))
    )
    if (!matches.length) return this.close()

    const sameMenu = this.token?.trigger === token.trigger && this.token.query === token.query &&
      this.matches.length === matches.length &&
      this.matches.every((choice, index) => choice.name === matches[index].name)
    this.token = token
    this.matches = matches
    if (sameMenu) return

    this.title.textContent = headings[token.trigger]
    this.list.replaceChildren(...matches.map((choice, index) => {
      const option = document.createElement("button")
      option.type = "button"
      option.tabIndex = -1
      option.id = this.list.id + "-" + index
      option.dataset.suggestionIndex = index
      option.setAttribute("role", "option")
      const label = document.createElement("strong")
      label.textContent = token.trigger === "@" ? choice.name : token.trigger + choice.name
      option.append(label)
      if (choice.description) {
        const description = document.createElement("span")
        description.textContent = choice.description
        option.append(description)
      }
      return option
    }))
    this.popup.hidden = false
    this.highlight(0)
  }

  highlight(index, scroll = false) {
    this.index = index
    const selected = this.list.children[index]
    for (const option of this.list.children) {
      option.setAttribute("aria-selected", String(option === selected))
    }
    this.surface.setAttribute("aria-activedescendant", selected.id)
    if (scroll) selected.scrollIntoView({block: "nearest"})
  }

  close() {
    this.token = null
    this.popup.hidden = true
    this.surface.removeAttribute("aria-activedescendant")
  }

  choose(index) {
    if (!this.token) return
    const {trigger, range} = this.token
    const choice = this.matches[index]
    this.close()
    if (!choice || !this.surface.contains(range.commonAncestorContainer)) return

    this.editor.select(range)
    if (trigger === "$") {
      document.execCommand("insertText", false, "$" + choice.name + " ")
    } else {
      document.execCommand("delete")
    }
    this.close()
    this.editor.sync()
    if (trigger === "@") this.setMention(choice.value)
    if (trigger === "/") choice.control.click()
  }

  setMention(value) {
    const select = this.form.querySelector("[data-mention-select]")
    if (!select) return
    select.value = value
    this.updateChip()
    select.dispatchEvent(new Event("input", {bubbles: true}))
  }

  updateChip() {
    const chip = this.form.querySelector("[data-mention-chip]")
    if (!chip) return
    const option = this.form.querySelector("[data-mention-select]")?.selectedOptions[0]
    chip.hidden = !option?.value
    if (chip.hidden) return
    const name = option.textContent.trim()
    chip.querySelector("[data-mention-name]").textContent = name
    chip.setAttribute("aria-label", "Remove mention of " + name)
  }

  keydown(event) {
    if (!this.token || event.isComposing || event.altKey || event.metaKey || event.ctrlKey || event.shiftKey) return

    if (event.key === "Escape") {
      event.preventDefault()
      this.close()
    } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault()
      const step = event.key === "ArrowDown" ? 1 : -1
      this.highlight((this.index + step + this.matches.length) % this.matches.length, true)
    } else if (event.key === "Enter" || event.key === "Tab") {
      event.preventDefault()
      this.choose(this.index)
    }
  }
}
