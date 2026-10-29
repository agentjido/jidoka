const template = document.createElement("template")

template.innerHTML = `
  <style>
    :host {
      --jidoka-cup-size: 72px;
      --jidoka-cup-color: #182323;
      --jidoka-cup-highlight: #33403f;
      --jidoka-steam-color: #71386f;
      --jidoka-steam-highlight: #96579a;
      --jidoka-tea-color: #f7f1e7;
      --jidoka-steam-speed: 4.6s;
      --jidoka-steam-lift: -5px;
      --jidoka-steam-drift: 1px;

      display: inline-grid;
      width: var(--jidoka-cup-size);
      height: var(--jidoka-cup-size);
      place-items: center;
      contain: layout paint style;
      isolation: isolate;
      line-height: 0;
    }

    svg {
      display: block;
      width: 100%;
      height: 100%;
      overflow: visible;
    }

    .steam {
      transform-box: fill-box;
      transform-origin: 50% 100%;
      will-change: transform, opacity;
    }

    .steam-left {
      animation: steam-left var(--jidoka-steam-speed) cubic-bezier(.45, 0, .25, 1) infinite;
    }

    .steam-right {
      animation: steam-right calc(var(--jidoka-steam-speed) * .92) cubic-bezier(.4, 0, .2, 1) -1.15s infinite;
    }

    .steam-glow {
      animation: steam-glow calc(var(--jidoka-steam-speed) * .78) ease-in-out -2.1s infinite;
      mix-blend-mode: screen;
      opacity: .18;
    }

    .vapor {
      opacity: 0;
      transform-box: fill-box;
      transform-origin: 50% 100%;
      will-change: transform, opacity;
    }

    .vapor-one {
      animation: vapor-rise calc(var(--jidoka-steam-speed) * 1.08) cubic-bezier(.35, 0, .18, 1) -1.8s infinite;
    }

    .vapor-two {
      animation: vapor-rise calc(var(--jidoka-steam-speed) * 1.2) cubic-bezier(.35, 0, .18, 1) -3.9s infinite;
    }

    .tea-line {
      animation: tea-breathe calc(var(--jidoka-steam-speed) * 1.35) ease-in-out infinite;
      transform-box: fill-box;
      transform-origin: center;
      will-change: transform, opacity;
    }

    @keyframes steam-left {
      0%, 100% {
        opacity: .82;
        transform: translate3d(0, 2px, 0) rotate(-1.4deg) scale(.98, .96);
      }
      34% {
        opacity: 1;
        transform: translate3d(-1.2px, -2px, 0) rotate(1.2deg) scale(1.01, 1.04);
      }
      70% {
        opacity: .76;
        transform: translate3d(var(--jidoka-steam-drift), var(--jidoka-steam-lift), 0) rotate(-.6deg) scale(.99, 1.09);
      }
    }

    @keyframes steam-right {
      0%, 100% {
        opacity: .78;
        transform: translate3d(.6px, 1px, 0) rotate(1.2deg) scale(.98, .98);
      }
      42% {
        opacity: .96;
        transform: translate3d(1.4px, -3px, 0) rotate(-1.5deg) scale(1.02, 1.06);
      }
      76% {
        opacity: .72;
        transform: translate3d(calc(var(--jidoka-steam-drift) * -.8), calc(var(--jidoka-steam-lift) * 1.2), 0) rotate(.8deg) scale(.99, 1.11);
      }
    }

    @keyframes vapor-rise {
      0%, 28% {
        opacity: 0;
        transform: translate3d(0, 4px, 0) rotate(-2deg) scale(.72);
      }
      42% {
        opacity: .34;
      }
      74% {
        opacity: .18;
        transform: translate3d(2px, -8px, 0) rotate(3deg) scale(.96, 1.12);
      }
      100% {
        opacity: 0;
        transform: translate3d(-1px, -17px, 0) rotate(-1deg) scale(.82, 1.2);
      }
    }

    @keyframes steam-glow {
      0%, 100% {
        opacity: .08;
        transform: translate3d(0, 3px, 0) scale(.94, .9);
      }
      50% {
        opacity: .22;
        transform: translate3d(0, -4px, 0) scale(1.04, 1.12);
      }
    }

    @keyframes tea-breathe {
      0%, 100% {
        opacity: .92;
        transform: scaleX(.985);
      }
      50% {
        opacity: 1;
        transform: scaleX(1.015);
      }
    }

    :host([paused]) .steam,
    :host([paused]) .tea-line,
    :host([paused]) .vapor {
      animation-play-state: paused;
    }

    :host([state="thinking"]) {
      --jidoka-steam-speed: 3.15s;
      --jidoka-steam-lift: -7px;
      --jidoka-steam-drift: 1.8px;
    }

    :host([state="working"]) {
      --jidoka-steam-speed: 2.35s;
      --jidoka-steam-lift: -9px;
      --jidoka-steam-drift: 2.4px;
    }

    :host([state="success"]) {
      --jidoka-steam-speed: 3.8s;
      --jidoka-steam-lift: -11px;
      --jidoka-steam-drift: .5px;
    }

    @media (prefers-reduced-motion: reduce) {
      .steam,
      .tea-line,
      .vapor {
        animation: none;
      }

      .steam-glow {
        display: none;
      }
    }
  </style>

  <svg viewBox="0 0 120 120" aria-hidden="true" focusable="false">
    <defs>
      <linearGradient id="steam" x1="38" y1="12" x2="78" y2="62" gradientUnits="userSpaceOnUse">
        <stop stop-color="var(--jidoka-steam-highlight)" />
        <stop offset="1" stop-color="var(--jidoka-steam-color)" />
      </linearGradient>
      <linearGradient id="cup" x1="44" y1="63" x2="72" y2="108" gradientUnits="userSpaceOnUse">
        <stop stop-color="var(--jidoka-cup-highlight)" />
        <stop offset=".55" stop-color="var(--jidoka-cup-color)" />
      </linearGradient>
    </defs>

    <g class="steam steam-glow" fill="url(#steam)" aria-hidden="true">
      <path d="M55 61c-12-8-16-20-11-31 4-9 14-16 12-28 13 11 17 26 9 37-5 7-13 12-10 22Z" />
      <path d="M61 61c-8-8-10-17-6-25 3-7 10-12 9-21 10 9 15 20 11 30-3 8-10 14-14 16Z" />
    </g>

    <path
      class="steam steam-left"
      fill="url(#steam)"
      d="M55 61C43 53 39 41 44 30C48 21 58 14 56 2C69 13 73 28 65 39C60 46 52 51 55 61Z"
    >
      <animate
        data-morph="left"
        attributeName="d"
        dur="5.8s"
        repeatCount="indefinite"
        calcMode="spline"
        keyTimes="0; .34; .7; 1"
        keySplines=".42 0 .2 1; .42 0 .2 1; .42 0 .2 1"
        values="
          M55 61C43 53 39 41 44 30C48 21 58 14 56 2C69 13 73 28 65 39C60 46 52 51 55 61Z;
          M56 61C46 51 43 40 49 29C54 20 62 15 59 3C70 15 71 29 63 40C58 47 51 53 56 61Z;
          M54 61C40 52 38 39 45 28C51 19 56 12 55 1C66 12 75 25 67 38C62 46 51 51 54 61Z;
          M55 61C43 53 39 41 44 30C48 21 58 14 56 2C69 13 73 28 65 39C60 46 52 51 55 61Z
        "
      />
    </path>
    <path
      class="steam steam-right"
      fill="url(#steam)"
      d="M61 61C53 53 51 44 55 36C58 29 65 24 64 15C74 24 79 35 75 45C72 53 65 59 61 61Z"
    >
      <animate
        data-morph="right"
        attributeName="d"
        begin="-1.15s"
        dur="5.2s"
        repeatCount="indefinite"
        calcMode="spline"
        keyTimes="0; .38; .72; 1"
        keySplines=".4 0 .2 1; .4 0 .2 1; .4 0 .2 1"
        values="
          M61 61C53 53 51 44 55 36C58 29 65 24 64 15C74 24 79 35 75 45C72 53 65 59 61 61Z;
          M60 61C54 52 53 43 58 35C62 28 68 22 66 14C77 25 80 37 74 47C70 54 64 59 60 61Z;
          M62 61C51 54 49 43 54 34C58 27 63 22 63 13C72 21 80 33 77 44C74 53 66 58 62 61Z;
          M61 61C53 53 51 44 55 36C58 29 65 24 64 15C74 24 79 35 75 45C72 53 65 59 61 61Z
        "
      />
    </path>

    <path
      class="vapor vapor-one"
      fill="var(--jidoka-steam-highlight)"
      d="M42 31C38 25 40 19 45 15C47 21 46 27 42 31Z"
    />
    <path
      class="vapor vapor-two"
      fill="var(--jidoka-steam-color)"
      d="M76 31C73 26 75 21 79 18C81 23 80 28 76 31Z"
    />

    <ellipse cx="60" cy="68" rx="39" ry="11" fill="var(--jidoka-cup-color)" />
    <ellipse class="tea-line" cx="60" cy="68" rx="31" ry="5.8" fill="var(--jidoka-tea-color)" />
    <path
      fill="url(#cup)"
      d="M21 69c1.5 22 14.5 38 34 41h10c19.5-3 32.5-19 34-41-8 5-22 8-39 8s-31-3-39-8Z"
    />
    <path
      fill="var(--jidoka-cup-color)"
      d="M47 104h26v4.5c0 4.5-4.5 7.5-13 7.5s-13-3-13-7.5V104Z"
    />
  </svg>
`

class JidokaCup extends HTMLElement {
  static observedAttributes = ["paused", "state"]

  constructor() {
    super()
    this.attachShadow({mode: "open"}).append(template.content.cloneNode(true))
    this.motionPreference = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.syncMotion = () => this.updateMotionPreference()
  }

  connectedCallback() {
    if (!this.hasAttribute("role")) this.setAttribute("role", "img")
    if (!this.hasAttribute("aria-label")) this.setAttribute("aria-label", "Jidoka")
    if (!this.hasAttribute("state")) this.setAttribute("state", "idle")
    this.motionPreference.addEventListener("change", this.syncMotion)
    this.updateMorphSpeed()
    this.updateMotionPreference()
  }

  disconnectedCallback() {
    this.motionPreference.removeEventListener("change", this.syncMotion)
  }

  attributeChangedCallback(name) {
    if (!this.isConnected) return
    if (name === "state") this.updateMorphSpeed()
    this.updateMotionPreference()
  }

  updateMorphSpeed() {
    const durations = {
      idle: [5.8, 5.2],
      thinking: [3.6, 3.2],
      working: [2.7, 2.4],
      success: [4.2, 3.8],
    }
    const [left, right] = durations[this.getAttribute("state")] || durations.idle
    const leftMorph = this.shadowRoot.querySelector('[data-morph="left"]')
    const rightMorph = this.shadowRoot.querySelector('[data-morph="right"]')

    leftMorph.setAttribute("dur", `${left}s`)
    rightMorph.setAttribute("dur", `${right}s`)
    leftMorph.beginElement?.()
    rightMorph.beginElement?.()
  }

  updateMotionPreference() {
    const svg = this.shadowRoot.querySelector("svg")
    const shouldPause = this.hasAttribute("paused") || this.motionPreference.matches

    if (shouldPause) svg.pauseAnimations?.()
    else svg.unpauseAnimations?.()
  }
}

if (!customElements.get("jidoka-cup")) {
  customElements.define("jidoka-cup", JidokaCup)
}
