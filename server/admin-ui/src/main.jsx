import React, { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import QRCode from 'qrcode';
import './style.css';

const origin = (import.meta.env.VITE_API_BASE_URL || '').replace(/\/$/, '');
const releaseOrigin = (import.meta.env.VITE_RELEASE_BASE_URL || origin || window.location.origin).replace(/\/$/, '');
const labels = { 'history.sync': '历史同步', 'statistics.advanced': '高级统计', 'score.parse': '云端乐谱解析' };
const statuses = { PENDING_REVIEW: '待审核', APPROVED: '已通过', REJECTED: '已拒绝', ACTIVATED: '已激活' };
const tabs = { users: '用户管理', registrations: '注册审核', groups: '分组与配额', releases: '程序包发布', audit: '审计日志' };
const explanations = { INVALID_MFA_CODE: '验证码无效或已过期', MFA_CODE_REPLAYED: '该验证码已使用，请等待下一组',
  MFA_BOOTSTRAP_REQUIRED: '首次绑定需要服务器配置的初始化凭据',
  RATE_LIMITED: '尝试次数过多，请稍后再试', GROUP_NAME_EXISTS: '分组名称已存在', STATE_CONFLICT: '状态已变化，请刷新',
  INVALID_QUOTA: '配额必须为 0 至 1000000 的整数',
  RELEASE_EXISTS: '该平台的版本已存在，请使用新版本', RELEASE_TOO_LARGE: '程序包不能超过 512 MiB',
  INVALID_RELEASE: '版本号、平台或发布状态无效', RELEASE_UPLOAD_BUSY: '另一个程序包正在上传',
  EMPTY_RELEASE: '程序包不能为空', INVALID_PACKAGE: '程序包格式或校验值异常，请核对文件和平台',
  RELEASE_MISMATCH: '更新包与发布信息不符，请核对打包时的平台和三段版本号。',
  UPLOAD_TIMEOUT: '上传超时，请重试', RELEASE_STORAGE_LOW: '服务器可用空间不足，请检查存储',
  RELEASE_NOT_FOUND: '版本或文件不可用，请检查发布记录及服务器文件' };

async function request(path, { method = 'GET', body, form, file } = {}) {
  const headers = {};
  if (method !== 'GET') {
    const response = await fetch(origin + '/admin/csrf', { credentials: 'include', cache: 'no-store' });
    if (!response.ok) throw new Error('无法获取请求凭证');
    const csrf = await response.json();
    headers[csrf.header] = csrf.token;
  }
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (file) headers['Content-Type'] = 'application/octet-stream';
  const response = await fetch(origin + path, {
    method, headers, credentials: 'include', cache: 'no-store',
    body: file || (form ? new URLSearchParams(form) : body === undefined ? undefined : JSON.stringify(body)),
  });
  if (!response.ok) {
    const detail = await response.json().catch(() => null);
    const error = new Error(explanations[detail?.code] || detail?.code || (response.status === 401 ? '凭据无效或会话已过期' : response.status === 429 ? explanations.RATE_LIMITED : `请求失败 (${response.status})`));
    error.status = response.status;
    throw error;
  }
  return response.headers.get('content-type')?.includes('json') ? response.json() : undefined;
}

function ReleaseForm({ busy, run, setNotice, setError, setReleases }) {
  const [file, setFile] = useState(null);
  const [dragging, setDragging] = useState(false);
  const [platform, setPlatform] = useState('windows-x64');
  const [version, setVersion] = useState('');
  const extension = platform === 'macos-universal' ? '.dmg' : '.zip';

  function selectPackage(files) {
    if (busy) return;
    setNotice('');
    setError('');
    setFile(null);
    if (files.length !== 1) return setError('每次请选择一个程序包');
    const next = files[0];
    if (!next.size || next.size > 512 * 1024 * 1024) return setError('请选择 512 MiB 以内的非空程序包');
    if (!/\.(zip|dmg)$/i.test(next.name)) return setError('请选择 ZIP 或 DMG 程序包');
    const match = /^BeatPeck-(Windows-x64|Windows-arm64|macOS-Universal)(?:-(\d+\.\d+\.\d+))?\.(zip|dmg)$/i.exec(next.name);
    if (match) {
      setPlatform(match[1].toLowerCase());
      if (match[2]) setVersion(match[2]);
    }
    setFile(next);
  }

  function uploadDraft(event) {
    event.preventDefault();
    if (!file || busy) return;
    if (!file.name.toLowerCase().endsWith(extension)) return setError('该平台需要 ' + extension + ' 程序包');
    const form = event.currentTarget;
    const notes = new FormData(form).get('notes');
    run(async () => {
      await request('/admin/api/releases/' + platform + '/' + version + '/draft?notes=' + encodeURIComponent(notes),
        { method: 'POST', file });
      form.reset();
      setFile(null);
      setVersion('');
      setNotice('已保存草稿。点击发布并确认后，用户才能下载和更新。');
      setReleases(await request('/admin/api/releases'));
    });
  }

  return <section className="panel" onDragOver={event => {
    if (!event.dataTransfer.types.includes('Files')) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = busy ? 'none' : 'copy';
    setDragging(!busy);
  }} onDragLeave={event => {
    if (!event.currentTarget.contains(event.relatedTarget)) setDragging(false);
  }} onDrop={event => {
    event.preventDefault();
    setDragging(false);
    if (event.dataTransfer.types.includes('Files')) selectPackage(event.dataTransfer.files);
  }}>
    <h2>上传程序包草稿</h2>
    <form className="release-form" onSubmit={uploadDraft}>
      <label className={'package-drop' + (dragging ? ' dragging' : '')}>
        <input type="file" accept=".zip,.dmg" aria-label="选择程序包" onChange={event => {
          if (event.target.files.length) selectPackage(event.target.files);
          event.target.value = '';
        }} />
        <strong>{dragging ? '松开以选择程序包' : file ? file.name : '拖入程序包，或点击选择文件'}</strong>
        <small>{file ? (file.size / 1024 / 1024).toFixed(2) + ' MiB · 点击或拖入新文件替换' : 'Windows ZIP / macOS DMG · 最多 512 MiB'}</small>
      </label>
      <div className="toolbar">
        <label>平台<select name="platform" value={platform} onChange={event => setPlatform(event.target.value)}><option value="windows-x64">Windows x64</option><option value="windows-arm64">Windows ARM64</option><option value="macos-universal">macOS 通用版</option></select></label>
        <label>发布版本<input name="version" value={version} onChange={event => setVersion(event.target.value)} placeholder="0.1.3" pattern="(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})" required /></label>
      </div>
      <label>更新说明（可选）<textarea name="notes" maxLength="500" rows="3" /></label>
      <button className="primary" disabled={!file || busy}>{busy ? '正在处理…' : '上传并保存草稿'}</button>
    </form>
  </section>;
}

function App() {
  const [auth, setAuth] = useState(null);
  const [data, setData] = useState(null);
  const [secret, setSecret] = useState('');
  const [qr, setQr] = useState('');
  const [tab, setTab] = useState(() => tabs[location.hash.slice(1)] ? location.hash.slice(1) : 'users');
  const [notice, setNotice] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [query, setQuery] = useState('');
  const [filter, setFilter] = useState('');
  const [selected, setSelected] = useState('');
  const [releases, setReleases] = useState([]);

  async function load() {
    try {
      const status = await request('/admin/mfa/status');
      setAuth(status);
      setData(status.verified ? await request('/admin/api/dashboard') : null);
    } catch (err) {
      if (err.status === 401) { setAuth(false); setData(null); return; }
      throw err;
    }
  }

  useEffect(() => { load().catch(err => setError(err.message)); }, []);

  useEffect(() => {
    if (data && tab === 'releases') request('/admin/api/releases').then(setReleases).catch(err => setError(err.message));
  }, [data, tab]);

  async function run(action) {
    setBusy(true); setError(''); setNotice('');
    try { await action(); }
    catch (err) {
      setError(err.message);
      if (err.status === 401 || err.status === 403) await load().catch(() => {});
    } finally { setBusy(false); }
  }

  function change(path, method, body, message = '已保存') {
    return run(async () => {
      const result = await request('/admin/api' + path, { method, body });
      setNotice(typeof message === 'function' ? message(result) : message);
      setData(await request('/admin/api/dashboard'));
    });
  }

  const submit = (callback) => (event) => {
    event.preventDefault();
    callback(new FormData(event.currentTarget));
  };
  const selectTab = (next) => { setTab(next); setQuery(''); setFilter(''); location.hash = next; };
  const user = data?.users.find(item => item.id === selected);

  return <div className={data ? 'shell' : 'access'}>
    {data && <aside><img className="brand-logo" src="/beatpeck.png" alt="BeatPeck" /><strong>BeatPeck</strong><small>管理台</small><nav>{Object.entries(tabs).map(([key, label]) =>
      <button key={key} className={tab === key ? 'active' : ''} onClick={() => selectTab(key)}>{label}</button>)}</nav></aside>}
    <main>
      <header><h1>{data ? tabs[tab] : 'BeatPeck 管理台'}</h1>
        {auth && <button disabled={busy} onClick={() => run(async () => {
          await request('/logout', { method: 'POST' }); setSecret(''); setQr(''); await load();
        })}>退出登录</button>}</header>
      {error && <p role="alert" className="error">{error}</p>}
      {notice && <p role="status" className="notice">{notice}</p>}
      <fieldset disabled={busy}>
      {auth === null && <p>正在连接后端… <button onClick={() => run(load)}>重试</button></p>}
      {auth === false && <form className="panel compact" onSubmit={submit(form => run(async () => {
        await request('/login', { method: 'POST', form }); await load();
      }))}>
        <label>管理员账号<input name="username" defaultValue="admin" autoComplete="username" required /></label>
        <label>密码<input name="password" type="password" autoComplete="current-password" required /></label>
        <button className="primary">登录</button>
      </form>}
      {auth && !auth.verified && <section className="panel compact"><h2>{auth.enrolled ? '验证身份' : '设置管理员 MFA'}</h2>
        {!auth.enrolled && !secret && <form onSubmit={submit(form => run(async () => {
          const { secret: value } = await request('/admin/mfa/enroll', { method: 'POST', body: { bootstrapToken: form.get('bootstrapToken') } });
          setSecret(value);
          setQr(await QRCode.toDataURL(`otpauth://totp/BeatPeck:admin?secret=${value}&issuer=BeatPeck`));
        }))}>
          <label>初始化凭据<input name="bootstrapToken" type="password" autoComplete="off" minLength="43" maxLength="43" required /></label>
          <button className="primary">生成绑定二维码</button>
        </form>}
        {secret && <><p>用验证器应用扫码，或手动输入密钥。</p>{qr && <img width="184" height="184" src={qr} alt="管理员 TOTP 绑定二维码" />}
          <code className="secret">{secret}</code></>}
        {(auth.enrolled || secret) && <form onSubmit={submit(form => run(async () => {
          await request('/admin/mfa/verify', { method: 'POST', body: { code: form.get('code') } });
          setSecret(''); setQr(''); await load();
        }))}><label>六位验证码<input name="code" inputMode="numeric" pattern="[0-9]{6}" maxLength="6" autoComplete="one-time-code" required /></label>
          <button className="primary">验证</button></form>}
      </section>}
      {data && <>
        {tab === 'registrations' && <section className="panel">
          <div className="toolbar"><label>注册状态<select value={filter} onChange={e => setFilter(e.target.value)}>
            <option value="">全部</option>{['PENDING_REVIEW','APPROVED','REJECTED','ACTIVATED'].map(status => <option key={status} value={status}>{statuses[status]}</option>)}</select></label>
            <button onClick={() => run(load)}>刷新</button></div>
          <div className="table-wrap"><table><thead><tr><th>联系方式</th><th>提交时间</th><th>状态</th><th>操作</th></tr></thead><tbody>
            {data.registrations.filter(row => !filter || row.state === filter).map(row => <tr key={row.id}>
              <td>{row.contact}<small>{row.channel === 'EMAIL' ? '邮箱' : '手机'}</small></td><td>{time(row.createdAt)}</td>
              <td>{statuses[row.state] || row.state}</td>
              <td className="actions">
                {['PENDING_REVIEW', 'REJECTED'].includes(row.state) &&
                  <button onClick={() => change(`/registrations/${row.id}/review`, 'POST', { approve: true })}>通过</button>}
                {row.state === 'PENDING_REVIEW' &&
                  <button onClick={() => change(`/registrations/${row.id}/review`, 'POST', { approve: false })}>拒绝</button>}
              </td>
            </tr>)}
          </tbody></table></div>{!data.registrations.some(row => !filter || row.state === filter) && <p className="empty">没有符合条件的注册申请。</p>}
        </section>}
        {tab === 'users' && <section className="panel"><label>搜索用户<input type="search" value={query} onChange={e => setQuery(e.target.value)} placeholder="邮箱或手机号" /></label>
          <div className="table-wrap"><table><thead><tr><th>账号</th><th>状态</th><th>分组</th><th>操作</th></tr></thead><tbody>{data.users.filter(row => row.contact.toLowerCase().includes(query.toLowerCase())).map(row =>
            <tr key={row.id}><td>{row.contact}</td><td>{row.enabled ? '启用' : '停用'}</td>
              <td><select aria-label={`${row.contact} 的分组`} value={row.groupId} onChange={e => change(`/users/${row.id}/group`, 'PUT', { groupId: e.target.value })}>
                <option value="">未分组</option>{data.groups.map(group => <option key={group.id} value={group.id}>{group.name}</option>)}</select></td>
              <td className="actions"><button onClick={() => setSelected(row.id)}>权限与配额</button>
                <button onClick={() => change(`/users/${row.id}/status`, 'POST', { enabled: !row.enabled })}>{row.enabled ? '停用' : '恢复'}</button>
                <button onClick={() => change(`/users/${row.id}/sessions`, 'DELETE', undefined, '已撤销所有设备会话')}>撤销会话</button></td></tr>)}</tbody></table></div>
          {!data.users.length && <p className="empty">暂无已激活账号。</p>}
          {user && <div className="detail"><div className="toolbar"><h2>{user.contact} 的权限与配额</h2><button onClick={() => setSelected('')}>关闭</button></div>
            {Object.entries(user.entitlements).map(([key, rule]) => <article key={key}><h3>{labels[key]}</h3>
              <p>{rule.enabled ? '已开通' : '未开通'} · {rule.dailyLimit === null ? '无日限额' : `剩余 ${rule.remainingToday} / ${rule.dailyLimit}`}{rule.expiresAt > 0 && ` · 到期 ${time(rule.expiresAt)}`}</p>
              <form className="inline" onSubmit={submit(form => change(`/users/${user.id}/entitlements`, 'POST',
                { capability: key, enabled: form.get('enabled') === 'true', days: Number(form.get('days')) }))}>
                <label>权限<select name="enabled" defaultValue={String(rule.enabled)}><option value="true">开通</option><option value="false">禁用</option></select></label>
                <label>有效天数<input name="days" type="number" min="0" max="365" defaultValue="0" required /></label>
                <button>保存权限</button><button type="button" onClick={() => change(`/users/${user.id}/entitlements/${key}`, 'DELETE')}>恢复继承</button></form>
              <form className="inline" onSubmit={submit(form => change(`/users/${user.id}/quotas/${key}`, 'PUT',
                { dailyLimit: form.get('limit') === '' ? null : Number(form.get('limit')) }))}>
                <label>个人日限额<input name="limit" type="number" min="0" max="1000000" placeholder="留空继承" /></label><button>保存配额</button></form>
            </article>)}</div>}
        </section>}
        {tab === 'groups' && <>
          <section className="panel"><h2>默认权限</h2><div className="toolbar">{Object.entries(data.defaults).map(([key, rule]) =>
            <label className="check" key={key}><input type="checkbox" checked={rule.enabled} onChange={e => change(`/defaults/${key}`, 'PUT', { enabled: e.target.checked })} />{labels[key]}</label>)}</div></section>
          <section className="panel"><h2>用户分组</h2>
            <form className="inline" onSubmit={submit(form => change('/groups', 'POST', { name: form.get('name') }))}><label>分组名称<input name="name" maxLength="80" required /></label><button className="primary">新增分组</button></form>
            {data.groups.map(group => <article key={group.id}><form className="inline" onSubmit={submit(form => change(`/groups/${group.id}`, 'PUT', { name: form.get('name') }))}>
              <label>名称<input name="name" defaultValue={group.name} maxLength="80" required /></label><button>保存名称</button>
              <button type="button" className="danger" onClick={() => { if (confirm(`删除「${group.name}」？成员将恢复为未分组。`)) change(`/groups/${group.id}`, 'DELETE'); }}>删除分组</button></form>
              {Object.entries(labels).map(([key, label]) => {
                const rule = data.groupRules.find(item => item.group_id === group.id && item.capability === key);
                const path = `/groups/${group.id}/rules/${key}`;
                return <form className="inline" key={key} onSubmit={submit(form => change(path, 'PUT', {
                  enabled: form.get('enabled') === 'true', dailyLimit: Number(form.get('limit')),
                }))}><strong>{label}</strong><small>{rule ? '使用分组规则' : '继承默认权限'}</small>
                  <label>权限<select name="enabled" defaultValue={String(Boolean(rule?.enabled ?? data.defaults[key].enabled))}><option value="true">开通</option><option value="false">禁用</option></select></label>
                  <label>每日上限<input name="limit" type="number" min="0" max="1000000" defaultValue={rule?.daily_limit ?? 0} required /></label>
                  <button>保存规则</button>{rule && <button type="button" onClick={() => change(path, 'DELETE')}>恢复继承</button>}</form>;
              })}
            </article>)}
          </section>
        </>}
        {tab === 'releases' && <>
          <ReleaseForm busy={busy} run={run} setNotice={setNotice} setError={setError} setReleases={setReleases} />
          <section className="panel"><div className="toolbar"><h2>发布记录</h2>
            <button onClick={() => run(async () => setReleases(await request('/admin/api/releases')))}>刷新</button></div>
            <div className="table-wrap"><table><thead><tr><th>平台 / 版本</th><th>文件</th><th>发布时间</th><th>状态</th><th>操作</th></tr></thead>
              <tbody>{releases.map(row => <tr key={row.platform + row.version}>
                <td>{row.platform}<small>{row.version}</small></td>
                <td>{row.filename}<small>{(row.size / 1024 / 1024).toFixed(2)} MiB</small><small title={row.sha256}>SHA-256: {row.sha256.slice(0, 12)}…</small>{row.notes && <small>{row.notes}</small>}</td>
                <td>{row.publishedAt ? time(row.publishedAt) : '—'}</td><td>{row.published ? '已发布' : row.publishedAt ? '已下架' : '草稿'}</td>
                <td className="actions">{row.published && <><a href={releaseOrigin + row.downloadPath} download={row.filename}>下载</a><button onClick={() => run(async () => { await navigator.clipboard.writeText(releaseOrigin + row.downloadPath); setNotice("下载链接已复制"); })}>复制链接</button></>}
                  <button disabled={busy} onClick={() => {
                    const label = row.platform + ' ' + row.version;
                    if (!confirm(row.published ? '确认下架 ' + label + '？' : '确认发布 ' + label + '？发布后将开放下载并加入自动更新渠道。')) return;
                    run(async () => {
                      await request('/admin/api/releases/' + row.platform + '/' + row.version, { method: 'PUT', body: { published: !row.published } });
                      setReleases(await request('/admin/api/releases'));
                      setNotice('发布状态已更新');
                    });
                  }}>{row.published ? '下架' : row.publishedAt ? '重新发布' : '发布'}</button></td>
              </tr>)}</tbody></table></div>
            {!releases.length && <p className="empty">暂无程序包发布记录。</p>}
          </section>
        </>}
        {tab === 'audit' && <section className="panel"><div className="toolbar"><p>最近 100 条管理操作</p><button onClick={() => run(load)}>刷新</button></div>
          <div className="table-wrap"><table><thead><tr><th>时间</th><th>管理员</th><th>操作</th><th>对象</th></tr></thead>
            <tbody>{data.audit.map((row, index) => <tr key={index}><td>{time(row.occurred_at)}</td><td>{row.actor}</td><td>{row.action}</td><td>{row.target}</td></tr>)}</tbody>
          </table></div>{!data.audit.length && <p className="empty">暂无审计记录。</p>}</section>}
      </>}
      </fieldset>
    </main>
  </div>;
}

function time(seconds) { return new Date(seconds * 1000).toLocaleString('zh-CN'); }
createRoot(document.getElementById('root')).render(<App />);
