/** Stores Supabase session data in the tab by default, or on the device when requested. */
export function createAuthSessionStorage(browser = globalThis) {
  const memory = new Map();
  let remember = null;

  function access(storage, operation, ...args) {
    try {
      return browser[storage][operation](...args);
    } catch {
      return undefined;
    }
  }

  return {
    choosePersistence(enabled) {
      remember = enabled === true;
    },
    storage: {
      getItem(key) {
        return (
          memory.get(key) ??
          access('sessionStorage', 'getItem', key) ??
          access('localStorage', 'getItem', key) ??
          null
        );
      },
      setItem(key, value) {
        const persistent =
          remember ??
          (access('sessionStorage', 'getItem', key) == null &&
            access('localStorage', 'getItem', key) != null);
        const target = persistent ? 'localStorage' : 'sessionStorage';
        access(persistent ? 'sessionStorage' : 'localStorage', 'removeItem', key);
        access(target, 'setItem', key, value);
        if (access(target, 'getItem', key) === value) memory.delete(key);
        else memory.set(key, value);
      },
      removeItem(key) {
        memory.delete(key);
        access('sessionStorage', 'removeItem', key);
        access('localStorage', 'removeItem', key);
      },
    },
  };
}
