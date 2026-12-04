import { useId, useState, type ReactNode } from 'react';

const KEY = 'trackferry.fold.';

const read = (id: string) => {
  try { return localStorage.getItem(KEY + id) !== '0'; } catch { return true; }
};

/** A shelf that folds: its heading stays, its contents go. The choice is kept per shelf,
    so an artist page opens the way it was left. */
export function Fold({ id, title, count, aside, children }: {
  id: string; title: string; count?: number; aside?: ReactNode; children: ReactNode;
}) {
  const [open, setOpen] = useState(() => read(id));
  const body = useId();
  const toggle = () => {
    const next = !open;
    setOpen(next);
    try { localStorage.setItem(KEY + id, next ? '1' : '0'); } catch { /* this visit only */ }
  };
  return (
    <section className={`shelf fold${open ? '' : ' is-folded'}`}>
      <header className="shelf-head fold-head">
        <h2>
          <button type="button" className="fold-btn" aria-expanded={open} aria-controls={body} onClick={toggle}>
            <svg className="chev" viewBox="0 0 12 12" width="12" height="12" aria-hidden="true"><path d="M4 2l4 4-4 4" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" /></svg>
            {title}{count !== undefined && <small className="num">{count}</small>}
          </button>
        </h2>
        {aside}
      </header>
      {open && <div id={body}>{children}</div>}
    </section>
  );
}
