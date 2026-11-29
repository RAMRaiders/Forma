import { el } from './dom.js';

/**
 * Forma's clock, in the bottom-left corner over every theme: hours and minutes as the language
 * in use writes them. It changes once a minute, on the minute: one redraw a minute, nothing
 * between (a Pi redraws the whole page for anything that moves). A theme restyles it from
 * outside (`forma-shell::part(clock)`), or draws its own (`"draws": ["clock"]` in its
 * theme.json).
 */
export class ClockView {
  readonly root = el('div', { class: 'clock', part: 'clock', 'aria-label': 'Time' });
  readonly #format = new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' });
  #timer: ReturnType<typeof setTimeout> | undefined;

  constructor(private readonly now: () => Date = () => new Date()) {}

  /** Shows the time now, and again at every minute until [`stop`]. */
  start(): void {
    this.stop();
    const tick = () => {
      const now = this.now();
      this.root.textContent = this.#format.format(now);
      const intoMinute = now.getSeconds() * 1000 + now.getMilliseconds();
      this.#timer = setTimeout(tick, 60_000 - intoMinute);
    };
    tick();
  }

  stop(): void {
    clearTimeout(this.#timer);
    this.#timer = undefined;
  }
}
