import { el } from './dom.js';

/**
 * Forma's clock, in the bottom-left corner over every theme: 24-hour hours and minutes, small,
 * after a thin clock face. It changes once a minute, on the minute: one redraw a minute, nothing
 * between (a Pi redraws the whole page for anything that moves). A theme restyles it from
 * outside (`forma-shell::part(clock)`), or draws its own (`"draws": ["clock"]` in its
 * theme.json).
 */
export class ClockView {
  readonly root = el('div', { class: 'clock', part: 'clock', 'aria-label': 'Time' });
  readonly #hours = el('span', { class: 'hours' });
  readonly #minutes = el('span', { class: 'minutes' });
  #timer: ReturnType<typeof setTimeout> | undefined;

  constructor(private readonly now: () => Date = () => new Date()) {
    this.root.innerHTML = FACE;
    this.root.append(
      this.#hours,
      el('span', { class: 'colon', 'aria-hidden': 'true' }, ':'),
      this.#minutes
    );
  }

  /** The time shown, as `HH:MM`. */
  get text(): string {
    return `${this.#hours.textContent}:${this.#minutes.textContent}`;
  }

  /** Shows the time now, and again at every minute until [`stop`]. */
  start(): void {
    this.stop();
    const tick = () => {
      const now = this.now();
      const two = (n: number) => String(n).padStart(2, '0');
      this.#hours.textContent = two(now.getHours());
      this.#minutes.textContent = two(now.getMinutes());
      this.root.setAttribute('aria-label', `Time ${this.text}`);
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

/** A thin clock face, hands at ten past ten. */
const FACE =
  '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"><circle cx="8" cy="8" r="6.3"/><path d="M8 4.6V8l2.6 1.6"/></svg>';
