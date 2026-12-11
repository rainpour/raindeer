// Serves each step of the dead man's switch only once its time has come. Written by "rain switch build".
const OPENS_AT = {}; // OPENS_AT

export async function onRequest({ params, next }) {
  const wait = Math.ceil(OPENS_AT[params.name.replace(/\.txt$/, '')] - Date.now() / 1000);
  if (!(wait > 0)) return next();

  return new Response(`This step isn't open yet. Try again in ${wait} seconds.\n`, {
    status: 429,
    headers: { 'content-type': 'text/plain', 'retry-after': String(wait), 'cache-control': 'no-store' }
  });
}
