import type { Forma, Task } from '@ramraiders/forma-sdk';
import { el } from './dom.js';
import { LINGER_MS, ProgressCard } from './progresscard.js';

/**
 * Forma's heavy background work at the top of the screen, a card each (`tasks:changed`): a
 * scrape of systems, game files being identified, LaunchBox's data built again. Forma runs one
 * at a time; one waiting for its turn says so. Shown over the menu too.
 */
export class TaskCards {
  readonly root = el('div', { class: 'progress-cards' });
  readonly #cards = new Map<number, { card: ProgressCard; since: Since | null }>();

  constructor(forma: Forma) {
    forma.events.on('tasks:changed', (tasks) => this.show(tasks));
    forma.tasks
      .list()
      .then((tasks) => this.show(tasks))
      .catch(() => {});
  }

  show(tasks: Task[]): void {
    for (const [id, { card }] of this.#cards) {
      if (!tasks.some((t) => t.id === id)) this.#drop(id, card);
    }
    for (const task of tasks) {
      let shown = this.#cards.get(task.id);
      if (!shown) {
        const card = new ProgressCard(`${task.kind}-progress`);
        shown = { card, since: null };
        this.#cards.set(task.id, shown);
        this.root.append(card.root);
      }
      const { card } = shown;
      const share = task.total ? task.done / task.total : 0;
      const count = task.total ? `${task.done} / ${task.total}` : '';
      if (task.ended !== null) {
        // Nothing worth a word (no files were new): it goes at once.
        if (!task.ended) {
          this.#drop(task.id, card);
          continue;
        }
        card.show(task.title, count, task.ended, share, true);
        // Its card stays a moment, then makes room.
        this.#cards.delete(task.id);
        setTimeout(() => card.root.remove(), LINGER_MS);
        continue;
      }
      if (!task.running) {
        card.show(task.title, 'Waiting', task.current ?? '', share);
        continue;
      }
      shown.since = since(shown.since, task);
      const left = timeLeft(shown.since, task);
      card.show(
        task.title,
        left ? `${count} · ${left}` : count,
        task.current ?? 'Starting…',
        share
      );
    }
  }

  #drop(id: number, card: ProgressCard): void {
    card.hide();
    card.root.remove();
    this.#cards.delete(id);
  }
}

/** Where a task's time left is measured from: how far it was, and when, under this title. */
interface Since {
  title: string;
  done: number;
  at: number;
}

/** Measured afresh when the task goes on to another system (its title) or starts over. */
function since(was: Since | null, task: Task): Since {
  if (!was || was.title !== task.title || task.done < was.done) {
    return { title: task.title, done: task.done, at: Date.now() };
  }
  return was;
}

/**
 * About how long it has left, from how fast it went so far: only once there is enough to tell
 * (a few steps, half a minute), as a whole system of discs is hours.
 */
function timeLeft(from: Since, task: Task): string {
  const went = task.done - from.done;
  const spent = Date.now() - from.at;
  if (went < 3 || spent < 30_000) return '';
  const minutes = Math.max(1, Math.round(((task.total - task.done) * spent) / went / 60_000));
  if (minutes < 60) return `~${minutes} min left`;
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;
  return rest ? `~${hours} h ${rest} min left` : `~${hours} h left`;
}
