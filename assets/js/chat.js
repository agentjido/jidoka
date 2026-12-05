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
