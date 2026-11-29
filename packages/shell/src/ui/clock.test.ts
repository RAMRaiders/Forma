// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest';

import { ClockView } from './clock.js';

afterEach(() => vi.useRealTimers());

describe('ClockView', () => {
  it('shows 24-hour time and changes it on the minute, not before', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date(2026, 10, 29, 21, 59, 30));
    const clock = new ClockView();
    clock.start();
    expect(clock.text).toBe('21:59');
    vi.advanceTimersByTime(29_000);
    expect(clock.text).toBe('21:59');
    vi.advanceTimersByTime(1_000);
    expect(clock.text).toBe('22:00');
    expect(clock.root.getAttribute('aria-label')).toBe('Time 22:00');
    clock.stop();
    vi.advanceTimersByTime(60_000);
    expect(clock.text).toBe('22:00');
  });

  it('pads the small hours', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date(2026, 10, 29, 7, 5));
    const clock = new ClockView();
    clock.start();
    expect(clock.text).toBe('07:05');
    clock.stop();
  });
});
