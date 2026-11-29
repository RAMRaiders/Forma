import { el } from './dom.js';

/**
 * Forma's clock, in the bottom-left corner over every theme: 24-hour hours and minutes, plain
 * and small, for the theme to dress and place. It changes once a minute, on the minute: one redraw a minute, nothing
 * between (a Pi redraws the whole page for anything that moves). A theme restyles it from
 * outside (`forma-shell::part(clock)`, and `clock-hours`, `clock-colon`, `clock-minutes`), or
 * draws its own (`"draws": ["clock"]` in its
 * theme.json).
 */
export class ClockView {
  readonly root = el('div', { class: 'clock', part: 'clock', 'aria-label': 'Time' });
  readonly #hours = el('span', { class: 'hours', part: 'clock-hours' });
  readonly #minutes = el('span', { class: 'minutes', part: 'clock-minutes' });
  #timer: ReturnType<typeof setTimeout> | undefined;

  constructor(private readonly now: () => Date = () => new Date()) {
    this.root.append(
      this.#hours,
      el('span', { class: 'colon', part: 'clock-colon', 'aria-hidden': 'true' }, ':'),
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
