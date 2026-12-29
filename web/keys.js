// keys.js: keys of HMAC-SHA-256 that the browser makes and keeps, and that
// no script can read (WebCrypto, not extractable), for web/page.js and
// web/worker-host.js.
//
// A key is kept as its CryptoKey in the IndexedDB "alang-keys", object
// store "keys", under its name.  A script of the site can use it (make a
// code with it) but never see its bytes, so a copy of the site's files
// alone gives nothing that the key gives.

const DATABASE = "alang-keys";

let database = null;

function open() {
    if (!database) {
        database = new Promise((resolve, reject) => {
            const request = indexedDB.open(DATABASE, 1);
            request.onupgradeneeded = () => request.result.createObjectStore("keys");
            request.onsuccess = () => resolve(request.result);
            request.onerror = () => reject(request.error);
        });
        database.catch(() => { database = null; });
    }
    return database;
}

// work(store) makes a request; the promise gives its result once the
// transaction is done.
function store(mode, work) {
    return open().then((db) => new Promise((resolve, reject) => {
        const tx = db.transaction("keys", mode);
        const request = work(tx.objectStore("keys"));
        tx.oncomplete = () => resolve(request.result);
        tx.onerror = tx.onabort = () => reject(tx.error);
    }));
}

// Run work while this script alone works on the keys of the site, also
// against other tabs (a lock of the Web Locks API), where there are locks.
function alone(work) {
    const locks = globalThis.navigator && navigator.locks;
    return locks ? locks.request("alang-keys", work) : work();
}

// A new key of the name: 1, or 0 when there is one of that name; it is
// never replaced.
export function keyMake(name) {
    return alone(async () => {
        if ((await store("readonly", (s) => s.get(name))) !== undefined) return 0;
        const key = await crypto.subtle.generateKey({ name: "HMAC", hash: "SHA-256", length: 256 }, false, ["sign", "verify"]);
        await store("readwrite", (s) => s.put(key, name));
        return 1;
    });
}

// The 32 bytes of HMAC-SHA-256 with the key of the name over data, or null
// when there is no such key.
export async function keyMac(name, data) {
    const key = await store("readonly", (s) => s.get(name));
    if (key === undefined) return null;
    return new Uint8Array(await crypto.subtle.sign("HMAC", key, data));
}

// The key of the name is gone: 1, or 0 when there was none.
export function keyDrop(name) {
    return alone(async () => {
        if ((await store("readonly", (s) => s.get(name))) === undefined) return 0;
        await store("readwrite", (s) => s.delete(name));
        return 1;
    });
}
