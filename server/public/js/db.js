// Local storage. Everything the app needs offline lives in IndexedDB.
// The app only uses the small interface below (get/put/del/all/clear), so tests can swap in MemoryStore.

export const STORES = ['wishlist', 'watched', 'meta', 'tmdb', 'posters', 'library'];

// ---- In-memory implementation (used by the Node tests) ----
export class MemoryStore {
  constructor() { this.d = Object.fromEntries(STORES.map((s) => [s, new Map()])); }
  async get(store, key) { return this.d[store].get(key); }
  async put(store, key, value) { this.d[store].set(key, value); }
  async del(store, key) { this.d[store].delete(key); }
  async all(store) { return [...this.d[store].values()]; }
  async clear(store) { this.d[store].clear(); }
}

// ---- IndexedDB implementation (used in the browser) ----
export class IdbStore {
  constructor(name = 'reelshelf') { this.name = name; this.dbp = null; }

  // Open (and on first run create) the database. Each store uses out-of-line keys.
  open() {
    if (!this.dbp) {
      this.dbp = new Promise((resolve, reject) => {
        const req = indexedDB.open(this.name, 1);
        req.onupgradeneeded = () => STORES.forEach((s) => req.result.createObjectStore(s));
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error);
      });
    }
    return this.dbp;
  }

  // Run one request in a transaction and resolve with its result.
  async #run(store, mode, fn) {
    const db = await this.open();
    return new Promise((resolve, reject) => {
      const tx = db.transaction(store, mode);
      const req = fn(tx.objectStore(store));
      tx.oncomplete = () => resolve(req?.result);
      tx.onerror = () => reject(tx.error);
    });
  }
  get(store, key) { return this.#run(store, 'readonly', (s) => s.get(key)); }
  put(store, key, value) { return this.#run(store, 'readwrite', (s) => s.put(value, key)); }
  del(store, key) { return this.#run(store, 'readwrite', (s) => s.delete(key)); }
  all(store) { return this.#run(store, 'readonly', (s) => s.getAll()); }
  clear(store) { return this.#run(store, 'readwrite', (s) => s.clear()); }
}
