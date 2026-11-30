// @vitest-environment jsdom
import type { Forma, Task } from '@ramraiders/forma-sdk';
import { afterEach, describe, expect, it, vi } from 'vitest';

import { LINGER_MS } from './progresscard.js';
import { TaskCards } from './taskcards.js';

function fake() {
  let tell: (tasks: Task[]) => void = () => {};
  const forma = {
    events: {
      on: (_event: string, handler: (tasks: Task[]) => void) => {
        tell = handler;
        return () => {};
      }
    },
    tasks: { list: () => Promise.resolve([]) }
  } as unknown as Forma;
  const cards = new TaskCards(forma);
  const all = (sel: string) => [...cards.root.querySelectorAll(sel)].map((e) => e.textContent);
  return { cards, all, tell: (tasks: Task[]) => tell(tasks) };
}

const task = (over: Partial<Task>): Task => ({
  id: 1,
  kind: 'identify',
  title: 'Identifying Nintendo Entertainment System',
  running: true,
  done: 0,
  total: 0,
  current: null,
  ended: null,
  ...over
});

afterEach(() => vi.useRealTimers());

describe('TaskCards', () => {
  it('a card each: the one at work, how far and on what; the other waiting', () => {
    const { cards, all, tell } = fake();
    tell([
      task({ done: 3, total: 12, current: 'Blaster Master (USA).zip' }),
      task({ id: 2, kind: 'scrape', title: 'Scraping PlayStation', running: false })
    ]);
    expect(all('.title')).toEqual([
      'Identifying Nintendo Entertainment System',
      'Scraping PlayStation'
    ]);
    expect(all('.count')).toEqual(['3 / 12', 'Waiting']);
    expect(all('.rom')).toEqual(['Blaster Master (USA).zip', '']);
    // Themes can tell them apart.
    expect(cards.root.querySelector('.scrape-progress')?.getAttribute('part')).toBe(
      'scrape-progress'
    );
    expect(cards.root.querySelector<HTMLElement>('.bar i')!.style.transform).toBe('scaleX(0.25)');
  });

  it('an ended task says what it did, then goes; one that did nothing goes at once', () => {
    vi.useFakeTimers();
    const { cards, all, tell } = fake();
    tell([task({}), task({ id: 2, kind: 'scrape', title: 'Scraping NES', total: 9, done: 4 })]);
    tell([
      task({ ended: '' }),
      task({ id: 2, kind: 'scrape', title: 'Scraping done', total: 9, done: 9, ended: '6 found' })
    ]);
    expect(all('.title')).toEqual(['Scraping done']);
    expect(all('.rom')).toEqual(['6 found']);
    vi.advanceTimersByTime(LINGER_MS);
    expect(cards.root.children.length).toBe(0);
  });

  it('tells about how long a system has left, once there is enough to tell', () => {
    vi.useFakeTimers();
    const { all, tell } = fake();
    const at = (done: number, title = 'Identifying NES') =>
      tell([task({ title, done, total: 1000, current: `${done}.nes` })]);
    at(0);
    expect(all('.count')).toEqual(['0 / 1000']);
    vi.advanceTimersByTime(20_000);
    at(10);
    expect(all('.count')).toEqual(['10 / 1000']);
    // 20 files a minute: 980 to go is 49 minutes.
    vi.advanceTimersByTime(40_000);
    at(20);
    expect(all('.count')).toEqual(['20 / 1000 · ~49 min left']);
    // Another system starts over.
    at(0, 'Identifying SNES');
    expect(all('.count')).toEqual(['0 / 1000']);
  });
});
