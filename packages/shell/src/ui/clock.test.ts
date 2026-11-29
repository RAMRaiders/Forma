// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest';

import { ClockView } from './clock.js';

afterEach(() => vi.useRealTimers());

describe('ClockView', () => {
  it('shows the time and changes it on the minute, not before', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date(2026, 10, 29, 9, 41, 30));
    const clock = new ClockView();
    const shown = (h: number, m: number) =>
      new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' }).format(
        new Date(2026, 10, 29, h, m)
      );
    clock.start();
    expect(clock.root.textContent).toBe(shown(9, 41));
    vi.advanceTimersByTime(29_000);
    expect(clock.root.textContent).toBe(shown(9, 41));
    vi.advanceTimersByTime(1_000);
    expect(clock.root.textContent).toBe(shown(9, 42));
    vi.advanceTimersByTime(60_000);
    expect(clock.root.textContent).toBe(shown(9, 43));
    clock.stop();
    vi.advanceTimersByTime(60_000);
    expect(clock.root.textContent).toBe(shown(9, 43));
  });
});
