import { defineConfig, loadEnv } from 'vite';
import { readFileSync } from 'node:fs';

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), '');
  const target = process.env.API_PROXY_TARGET || env.API_PROXY_TARGET || 'http://127.0.0.1:8080';
  const key = process.env.DEV_TLS_KEY || env.DEV_TLS_KEY;
  const cert = process.env.DEV_TLS_CERT || env.DEV_TLS_CERT;
  const https = key && cert ? { key: readFileSync(key), cert: readFileSync(cert) } : undefined;
  const frontendOrigin = `${https ? 'https' : 'http'}://127.0.0.1:5173`;
  const api = { target, changeOrigin: true, cookieDomainRewrite: '', configure(proxy) {
    proxy.on('proxyReq', (outbound, incoming) => {
      if (incoming.headers.origin === frontendOrigin) outbound.removeHeader('origin');
    });
  } };
  return { server: { host: '127.0.0.1', port: 5173, strictPort: true, https, proxy: {
    '/admin': api, '/login': api, '/logout': api, '/v1': api,
  } } };
});
