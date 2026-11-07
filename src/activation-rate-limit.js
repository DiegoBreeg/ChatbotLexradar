// Bounded, process-local protection in addition to high-entropy activation codes.
export function createActivationLimiter({ now = Date.now, windowMs = 15 * 60_000, perAddress = 20, globalLimit = 300, maxAddresses = 4096 } = {}) {
  const addresses = new Map();
  let total = { start: now(), count: 0 };
  return (address) => {
    const time = now();
    if (time - total.start >= windowMs) total = { start: time, count: 0 };
    for (const [key, value] of addresses) if (time - value.start >= windowMs) addresses.delete(key);
    let bucket = addresses.get(address);
    if (!bucket) {
      if (addresses.size >= maxAddresses) return false;
      bucket = { start: time, count: 0 };
      addresses.set(address, bucket);
    }
    if (total.count >= globalLimit || bucket.count >= perAddress) return false;
    total.count += 1;
    bucket.count += 1;
    return true;
  };
}
