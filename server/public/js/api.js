// Talks to the Reelshelf Worker. Same origin as the page, so no server address and no CORS.
// Mirrors api_client.dart: JSON bodies, Bearer token, errors as {error: "..."}.

export class ApiError extends Error {
  constructor(message, status) { super(message); this.status = status; }
}

export function makeApi({ getToken, onUnauthorized, fetchImpl = (...a) => fetch(...a), base = '' }) {
  async function call(method, path, body, auth = true) {
    const headers = { 'Content-Type': 'application/json' };
    const token = auth ? getToken() : null;
    if (token) headers.Authorization = `Bearer ${token}`;
    let res;
    try {
      res = await fetchImpl(base + path, { method, headers, body: body ? JSON.stringify(body) : undefined });
    } catch {
      throw new ApiError('You are offline', 0); // network failure: caller keeps data and retries later
    }
    let data = {};
    try { data = await res.json(); } catch { /* empty body */ }
    if (res.status === 401 && auth && token) { onUnauthorized?.(); throw new ApiError('Session expired, sign in again', 401); }
    if (!res.ok) throw new ApiError(data.error || `Server error ${res.status}`, res.status);
    return data;
  }
  const device = 'web';
  return {
    login: (username, password) => call('POST', '/auth/login', { username, password, device }, false),
    signup: (username, password, inviteCode) => call('POST', '/auth/signup', { username, password, inviteCode, device }, false),
    logout: () => call('POST', '/auth/logout', {}),
    me: () => call('GET', '/me'),
    sync: (payload) => call('POST', '/sync', payload),
    invite: (makeAdmin) => call('POST', '/admin/invites', { days: 7, makeAdmin: !!makeAdmin }),
    reports: () => call('GET', '/admin/reports'),
    clearReports: () => call('POST', '/admin/reports/clear', {}),
    changePassword: (currentPassword, newPassword) => call('POST', '/auth/password', { currentPassword, newPassword, device }),
    exportAccount: (password) => call('POST', '/account/export', { password }),
    deleteAccount: (password) => call('POST', '/account/delete', { password }),
    library: () => call('GET', '/library'),
    tmdbGet: (path, params = {}) => call('GET', `/tmdb${path}?${new URLSearchParams(params)}`),
    friendLibrary: (username) => call('GET', `/users/${encodeURIComponent(username)}/library`),
    friendSources: (username) => call('GET', `/users/${encodeURIComponent(username)}/sources`),
  };
}
