import { spawn } from 'node:child_process';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';
import { build, preview } from 'vite';

const root = fileURLToPath(new URL('.', import.meta.url));
const port = 15173;
const origin = `http://localhost:${port}`;
const target = 'http://127.0.0.1:18473';
const outDir = join(root, '..', 'target', 'remote-admin');
const options = { root, configFile: false, envFile: false,
  define: {
    'import.meta.env.VITE_API_BASE_URL': '""',
    'import.meta.env.VITE_RELEASE_BASE_URL': JSON.stringify('https://47.93.227.43:28473'),
  },
  build: { outDir }, logLevel: 'warn',
  plugins: [{ name: 'remote-title', transformIndexHtml: html =>
    html.replace('<title>BeatPeck 管理台</title>', '<title>BeatPeck 线上管理台</title>') }] };

await build(options);
if (process.argv.includes('--build-only')) process.exit(0);
const ssh = spawn('ssh.exe', [
  '-NT', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
  '-o', 'IdentitiesOnly=yes', '-o', 'ExitOnForwardFailure=yes',
  '-o', 'ServerAliveInterval=30', '-o', 'ServerAliveCountMax=3',
  '-i', join(homedir(), '.ssh', 'beatpeck_root_ed25519'),
  '-L', '127.0.0.1:18473:127.0.0.1:18083', 'root@47.93.227.43',
], { stdio: 'ignore', windowsHide: true });
let server;
let stopped = false;
function stop() {
  stopped = true;
  server?.httpServer.close();
  if (ssh.exitCode === null) ssh.kill();
}
ssh.once('exit', stop);
ssh.once('error', stop);
process.once('SIGINT', stop);
process.once('SIGTERM', stop);
process.once('exit', stop);

try {
  for (let attempt = 0; ; attempt++) {
    await delay(300);
    if (stopped || attempt >= 35) throw new Error('SSH 管理通道无法连接，请检查密钥和端口。');
    const response = await fetch(target + '/healthz', { signal: AbortSignal.timeout(1500) }).catch(() => null);
    if (response?.ok && (await response.json()).status === 'UP') break;
  }
  const api = {
    target, changeOrigin: true,
    configure(proxy) {
      proxy.on('proxyReq', outbound => outbound.removeHeader('origin'));
    },
  };
  server = await preview({
    ...options,
    plugins: [{
      name: 'remote-admin-local-only',
      configurePreviewServer(app) {
        app.middlewares.use((req, res, next) => {
          const { host, origin: from, 'sec-fetch-site': site } = req.headers;
          if (host !== `localhost:${port}` || (from && from !== origin) ||
              (site && !['same-origin', 'none'].includes(site) && req.url !== '/')) {
            res.writeHead(403).end();
            return;
          }
          res.setHeader('X-Frame-Options', 'DENY');
          next();
        });
      },
    }],
    preview: { host: '127.0.0.1', port, strictPort: true, cors: false,
      proxy: { '^/admin/': api, '^/login$': api, '^/logout$': api } },
  });
  if (stopped) stop();
  else console.log('BeatPeck 服务器管理台', origin);
} catch (err) {
  stop();
  throw err;
}
