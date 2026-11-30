const COOKIE_NAME = 'lexradar_team_session';
const fail = () => { throw Object.assign(new Error('Origem da sessao invalida. Atualize a pagina e entre novamente.'), { status: 403 }); };

function secure(req) {
  // Public ingress is stamped by the TLS gateway; direct service access is private.
  return req.headers['x-connector-public'] === '1' || Boolean(req.socket?.encrypted);
}

function originOf(req) {
  try {
    const origin = new URL(`${secure(req) ? 'https' : 'http'}://${req.headers.host}`);
    return origin.origin;
  } catch { return ''; }
}

export function assertPanelOrigin(req) {
  const site = req.headers['sec-fetch-site'];
  if (site && !['same-origin', 'none'].includes(site)) fail();
  // Cookies are ambient credentials. Every mutating browser request must prove
  // its exact origin, including the port; SameSite alone is not a CSRF guard.
  if (req.headers.origin !== originOf(req)) fail();
}

export function panelSessionToken(req) {
  const values = String(req.headers.cookie || '').split(';')
    .map(value => value.trim()).filter(value => value.startsWith(`${COOKIE_NAME}=`));
  if (values.length !== 1) return '';
  const token = values[0].slice(COOKIE_NAME.length + 1);
  return /^[A-Za-z0-9_-]{43}$/.test(token) ? token : '';
}

export function setPanelSessionCookie(req, res, token, expiresAt) {
  const expires = new Date(expiresAt);
  const maxAge = Math.max(0, Math.floor((expires.getTime() - Date.now()) / 1000));
  res.setHeader('set-cookie', `${COOKIE_NAME}=${token}; Path=/api/; HttpOnly; SameSite=Strict${secure(req) ? '; Secure' : ''}; Max-Age=${maxAge}; Expires=${expires.toUTCString()}`);
}

export function clearPanelSessionCookie(req, res) {
  res.setHeader('set-cookie', `${COOKIE_NAME}=; Path=/api/; HttpOnly; SameSite=Strict${secure(req) ? '; Secure' : ''}; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT`);
}

export function assertPanelSessionRequest(req) {
  const site = req.headers['sec-fetch-site'];
  if (site && !['same-origin', 'none'].includes(site)) fail();
  if (!['GET', 'HEAD'].includes(req.method)) assertPanelOrigin(req);
}
