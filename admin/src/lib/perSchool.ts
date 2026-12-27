/**
 * What a page shows about the chosen school (SDD §22.20). A form is saved to the school its values were read from and no other: nothing
 * counts as shown while a read is pending or after it failed, and an answer for a school no longer selected is dropped.
 */
export function schoolView<T>(view: {
  read: (id: string) => Promise<T>;
  blank: () => void;
  show: (data: T, id: string) => void;
  failed: (e: unknown) => void;
  /** Turns the controls that write on or off. */
  enable?: (on: boolean) => void;
}) {
  let latest = 0;
  // '' is a target too (the platform default), so "nothing shown" is null.
  let shown: string | null = null;
  const sync = () => view.enable?.(shown !== null);
  return {
    get shown() {
      return shown;
    },
    /** Puts the controls back where they belong after something else (a finished request's button) re-enabled one. */
    sync,
    async load(id: string): Promise<void> {
      const mine = ++latest;
      shown = null;
      view.blank();
      sync();
      try {
        const data = await view.read(id);
        if (mine !== latest) return;
        view.show(data, id);
        shown = id;
        sync();
      } catch (e) {
        if (mine === latest) view.failed(e);
      }
    },
    /** Sends a change for the school shown and shows the answer. False: nothing is shown, so nothing was sent. */
    async write(send: (id: string) => Promise<T>): Promise<boolean> {
      const id = shown;
      if (id === null) return false;
      const mine = latest;
      const data = await send(id);
      if (mine === latest) view.show(data, id);
      return true;
    },
  };
}
