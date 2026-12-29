// api.akifi.pro → the current backend (ORIGIN in wrangler.toml).
// Apps know only this address, so the backend moves by changing ORIGIN, without an app update.
// Nothing is logged here on purpose: request headers and URLs carry tokens.
export default {
  fetch(request, env) {
    const origin = new URL(env.ORIGIN);
    // Set the parts one by one: resolving the path against ORIGIN would let `//other.host/` escape it.
    const url = new URL(request.url);
    url.protocol = origin.protocol;
    url.hostname = origin.hostname;
    url.port = origin.port;
    // Redirects (sign-in with Google) belong to the caller. WebSocket upgrades pass through as they are.
    return fetch(new Request(url, request), { redirect: 'manual' });
  },
};
