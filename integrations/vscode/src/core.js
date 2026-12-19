'use strict';
const fs = require('node:fs');
const path = require('node:path');
const cp = require('node:child_process');
const os = require('node:os');
const BEGIN = '# BEGIN MCP4SAS VS CODE (managed)';
const END = '# END MCP4SAS VS CODE (managed)';
async function cleanupStaging(staging, warn = () => {}, remove = fs.promises.rm.bind(fs.promises)) {
  const resolved = path.resolve(staging);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith('mcp4sas-source-')) {
    warn(`Temporary cleanup refused outside the installer-owned location: ${resolved}`);
    return false;
  }
  try {
    await remove(resolved, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
    return true;
  } catch (error) {
    warn(`Temporary cleanup warning (${error.code || 'error'}): ${resolved}. Windows denied removal; this does not change the source-copy or installer result. The temporary download was retained. Close programs using it and remove it later if needed.`);
    return false;
  }
}
function installSourceFiles(source, target) {
  assertRepo(source);
  const files = [];
  function walk(dir, relative = '') {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      if (!relative && entry.name === '.git') continue;
      const rel = path.join(relative, entry.name);
      if (entry.isDirectory()) walk(path.join(source, rel), rel);
      else if (entry.isFile()) files.push(rel);
      else throw new Error(`Unsupported source entry: ${rel}`);
    }
  }
  walk(source);
  for (const rel of files) {
    const dest = path.join(target, rel);
    let parent = path.dirname(dest);
    while (parent !== target && parent.startsWith(target + path.sep)) {
      if (fs.existsSync(parent) && (!fs.lstatSync(parent).isDirectory() || fs.lstatSync(parent).isSymbolicLink())) throw new Error(`Installation conflicts with existing path: ${parent}`);
      parent = path.dirname(parent);
    }
    if (fs.existsSync(dest) && (!fs.lstatSync(dest).isFile() || fs.lstatSync(dest).isSymbolicLink() || !fs.readFileSync(dest).equals(fs.readFileSync(path.join(source, rel))))) throw new Error(`Installation would overwrite ${dest}. Keep your file and use another open folder, or choose an existing MCP4SAS installation.`);
  }
  for (const rel of files) {
    const dest = path.join(target, rel);
    if (!fs.existsSync(dest)) { fs.mkdirSync(path.dirname(dest), { recursive: true }); fs.copyFileSync(path.join(source, rel), dest, fs.constants.COPYFILE_EXCL); }
  }
  assertRepo(target);
}

function run(command, args, options = {}) {
  return new Promise((resolve, reject) => {
    cp.execFile(command, args, { windowsHide: true, maxBuffer: 2 * 1024 * 1024, ...options }, (error, stdout, stderr) => {
      if (error) { error.message = `${path.basename(command)} failed (exit ${error.code}). ${stderr || stdout}`; reject(error); }
      else resolve(stdout.trim());
    });
  });
}
function platformInstaller(platform) {
  if (platform === 'win32') return 'install_cygwin.sh';
  if (platform === 'darwin') return 'install_macos.sh';
  if (platform === 'linux') return 'install_ubuntu.sh';
  throw new Error('Supported desktop hosts: Windows/Cygwin, macOS, Ubuntu/Debian Linux.');
}
function cygwinEnvironment(perl, base = process.env) {
  const env = { ...base };
  const key = Object.keys(env).find(k => k.toLowerCase() === 'path') || 'PATH';
  const inherited = env[key] || '';
  for (const k of Object.keys(env)) if (k.toLowerCase() === 'path') delete env[k];
  env.PATH = path.dirname(perl) + (inherited ? ';' + inherited : '');
  return env;
}
function caBundleEnvironment(bundle, base = process.env) {
  const env = { ...base };
  for (const key of ['MCP4SAS_CA_BUNDLE', 'CURL_CA_BUNDLE', 'SSL_CERT_FILE', 'GIT_SSL_CAINFO']) {
    if (!env[key]) env[key] = bundle;
  }
  return env;
}
async function assertWritableProject(directory, perl, { platform = process.platform, runCommand = run, filesystem = fs } = {}) {
  const probe = path.join(directory, `.mcp4sas-write-${require('node:crypto').randomUUID()}`);
  const token = require('node:crypto').randomUUID();
  let created = false;
  let failed = false;
  try {
    if (!filesystem.statSync(directory).isDirectory()) throw new Error('not a directory');
    filesystem.writeFileSync(probe, token, { flag: 'wx' }); created = true;
    if (platform === 'win32' && perl) {
      // Use the process cwd and literal argv: no Windows path is interpolated into Bash.
      await runCommand(path.join(path.dirname(perl), 'bash.exe'), ['--noprofile', '--norc', '-c',
        'test "$(cat -- "$1")" = "$2" && printf "%s" "MCP4SAS Cygwin write OK" > "$1"',
        'mcp4sas-write-check', path.basename(probe), token], { cwd: directory, timeout: 10000, env: cygwinEnvironment(perl) });
      if (filesystem.readFileSync(probe, 'utf8') !== 'MCP4SAS Cygwin write OK') throw new Error('Cygwin did not update the same file');
    }
  } catch (error) {
    failed = true;
    throw new Error(`Cannot read and write the project folder from VS Code${platform === 'win32' && perl ? ' and Cygwin' : ''}: ${directory}. Use File > Open Folder to choose a writable local folder, or ask IT to grant your account access. ${error.message}`);
  } finally {
    if (created) {
      try { filesystem.unlinkSync(probe); }
      catch (error) { if (!failed) throw new Error(`Cannot remove the temporary write-check file ${probe}. Check this folder's permissions before continuing. ${error.message}`); }
    }
  }
  return directory;
}
function installedPerl(detected, selected) {
  if (detected || selected) return detected || selected;
  throw new Error('Perl was not found after installation. Choose the Perl executable used by MCP4SAS and retry.');
}
function discoveryReply(message) {
  if (message.id !== 1 && message.id !== 2) return null;
  if (message.error) throw new Error(message.error.message || 'MCP discovery failed. Inspect the MCP4SAS output.');
  if (message.id === 1) {
    if (!message.result || typeof message.result !== 'object') throw new Error('Backend returned an invalid MCP initialize response.');
    return { initialize: true };
  }
  if (!Array.isArray(message.result?.tools)) throw new Error('Backend returned an invalid MCP tool list.');
  return { tools: message.result.tools };
}
function assertRepo(repo) {
  for (const file of ['server.pl', 'run_sas_codes_or_files_in_ODA.pl', 'MCPDeps/SAS_ODA_Runner.pm', 'install/common.sh']) {
    if (typeof repo !== 'string' || !fs.existsSync(path.join(repo, file))) throw new Error(`MCP4SAS runtime folder is unavailable or incomplete: ${repo || '(not configured)'}; missing ${file}. Run MCP4SAS: Quick Setup and choose an existing installation or install into your open project folder.`);
  }
}
function shellQuote(value) { return "'" + value.replace(/'/g, "'\\''") + "'"; }
function launcher(config, relay, executable) {
  return { command: executable, args: [relay, '--config', config], env: { ELECTRON_RUN_AS_NODE: '1' } };
}
function mergeCodex(text, launch) {
  // Preserve every byte outside our bounded block. Refuse ambiguous/manual collisions.
  const toml = require('@iarna/toml');
  const before = toml.parse(text);
  if (/^\s*\[\[/.test(text)) throw new Error('Unsupported Codex configuration; add this server manually using the guide.');
  const starts = text.split(BEGIN).length - 1, ends = text.split(END).length - 1;
  if (starts !== ends || starts > 1) throw new Error('Malformed MCP4SAS managed block; configuration left unchanged.');
  let outside = text;
  let from, to;
  if (starts) {
    from = text.indexOf(BEGIN); to = text.indexOf(END) + END.length;
    if (!/^\s*$/.test(text.slice(from + BEGIN.length, text.indexOf(END)).replace(/^\s*(?:#.*|\[mcp_servers\.mcp4sas_vscode\]|(?:command|args|env|startup_timeout_sec|tool_timeout_sec)\s*=.*)\r?$/gm, ''))) {
      throw new Error('Unrecognized content in managed block; configuration left unchanged.');
    }
    outside = text.slice(0, from) + text.slice(to);
  }
  if (/^\s*\[\s*mcp_servers\s*\.\s*["']?mcp4sas_vscode(?:["']?\s*[.\]])/m.test(outside) || /^\s*(?:mcp_servers|["']mcp_servers["'])\s*=/m.test(outside)) {
    throw new Error('An existing mcp4sas_vscode server or inline MCP table needs manual review; configuration left unchanged.');
  }
  const q = JSON.stringify;
  const block = `${BEGIN}\n[mcp_servers.mcp4sas_vscode]\ncommand = ${q(launch.command)}\nargs = ${q(launch.args)}\nenv = { ELECTRON_RUN_AS_NODE = "1" }\nstartup_timeout_sec = 60\ntool_timeout_sec = 180\n${END}`;
  if (!starts && before.mcp_servers?.mcp4sas_vscode) throw new Error('An existing mcp4sas_vscode entry needs manual review; configuration left unchanged.');
  const result = starts ? text.slice(0, from) + block + text.slice(to) : text + (text && !text.endsWith('\n') ? '\n' : '') + '\n' + block + '\n';
  const after = toml.parse(result);
  if (before.mcp_servers) { delete before.mcp_servers.mcp4sas_vscode; if (!Object.keys(before.mcp_servers).length) delete before.mcp_servers; }
  if (after.mcp_servers) { delete after.mcp_servers.mcp4sas_vscode; if (!Object.keys(after.mcp_servers).length) delete after.mcp_servers; }
  if (!require('node:util').isDeepStrictEqual(before, after)) throw new Error('Configuration meaning would change; file left unchanged.');
  return result;
}
function writePrivate(file, contents) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const temporary = `${file}.tmp-${process.pid}`;
  fs.writeFileSync(temporary, contents, { mode: 0o600 });
  fs.renameSync(temporary, file);
}
function writeCodex(file, launch) {
  const original = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
  const changed = mergeCodex(original, launch);
  if (changed === original) return;
  if (original) fs.copyFileSync(file, `${file}.mcp4sas-${Date.now()}.bak`, fs.constants.COPYFILE_EXCL);
  writePrivate(file, changed);
}
async function toPosix(native, perl) {
  if (process.platform !== 'win32') return native;
  return run(path.join(path.dirname(perl), 'cygpath.exe'), ['-u', native], { env: cygwinEnvironment(perl) });
}
// Only check native paths here. Cygwin paths need the selected Perl's mount
// table, and relative paths are interpreted in the runner's working directory.
function assertSaspyConfig(config) {
  const file = config.saspyCfgfile;
  if (!file || !path.isAbsolute(file) || (process.platform === 'win32' && file.startsWith('/') && !file.startsWith('//'))) return;
  try {
    if (!fs.statSync(file).isFile()) throw Error('Expected a regular file');
    fs.accessSync(file, fs.constants.R_OK);
  } catch (cause) {
    throw new Error('Cannot read the saved SASPy configuration for ' + (config.saspyCfgname || 'oda') + ': ' + file +
      '. Restore the file or run MCP4SAS: Switch SAS Target and reselect your SAS installation. Then open a new terminal.', {cause});
  }
}
async function runtimeEnvironment(config) {
  assertSaspyConfig(config);
  const env = connectionEnvironment(config, { ...process.env, OPEN_RESULT: '0', SAS_ODA_AUTOLOAD_MACROS: '0' });
  if (config.java) env.SASPY_JAVA_WIN = config.java;
  if (process.platform === 'win32') {
    const bash = path.join(path.dirname(config.perl), 'bash.exe');
    const values = await run(bash, ['--noprofile', '--norc', '-c', 'printf "%s\\n" "$HOME"; printf "%s\\n" "$PATH"'], { env: cygwinEnvironment(config.perl) });
    const [home, ...rest] = values.split(/\r?\n/);
    if (home) env.HOME = home;
    env.PATH = path.dirname(config.perl).replace(/\\/g, '/') + ':' + rest.join('\n');
  }
  return env;
}
function connectionEnvironment(config, base = process.env) {
  const env = { ...base };
  env.SASPY_CFGNAME = config.saspyCfgname || env.SASPY_CFGNAME || 'oda';
  // An inherited local profile must not override a newly selected ODA target.
  if (config.saspyCfgname && !config.saspyCfgfile) delete env.SASPY_CFGFILE;
  if (config.saspyCfgfile) env.SASPY_CFGFILE = config.saspyCfgfile;
  if (config.python) env.PIPELINE_PYTHON_BIN = config.python;
  if (config.sessionPort) env.SAS_ODA_SESSION_PORT = String(config.sessionPort);
  return env;
}
function allocateSessionPort() {
  return new Promise((resolve, reject) => {
    const server = require('node:net').createServer(); server.once('error', reject);
    server.listen(0, '127.0.0.1', () => { const port = server.address().port; server.close(() => resolve(port)); });
  });
}
module.exports = { run, platformInstaller, installSourceFiles, cleanupStaging, connectionEnvironment, allocateSessionPort, cygwinEnvironment, caBundleEnvironment, assertWritableProject, installedPerl, discoveryReply, assertRepo, assertSaspyConfig, shellQuote, launcher, mergeCodex, writeCodex, writePrivate, toPosix, runtimeEnvironment, BEGIN, END };
