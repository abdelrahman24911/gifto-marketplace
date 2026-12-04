#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import {
  readFileSync,
  realpathSync,
  statSync,
} from "node:fs";
import { isIP } from "node:net";
import {
  basename,
  delimiter,
  dirname,
  isAbsolute,
  join,
  relative,
  resolve,
  sep,
} from "node:path";
import { fileURLToPath } from "node:url";

export const MARKER_DATABASE = "gifto_rehearsal_control";
export const MARKER_VALUE = "gifto-local-rehearsal-v1";
export const EXPECTED_USER = "postgres";
export const ALLOWED_HOSTS = new Set(["127.0.0.1", "localhost", "::1"]);
export const ALLOWED_PORTS = new Set(["5432"]);
export const DISPOSABLE_DATABASES = new Set([
  "gifto_rls_test",
  "gifto_rehearsal_full",
  "gifto_rehearsal_baseline_71",
  "gifto_rehearsal_m72",
  "gifto_rehearsal_m73",
  "gifto_rehearsal_m72_rollback",
  "gifto_rehearsal_m73_rollback",
  "gifto_parent_conc_test",
  "gifto_conc_test",
]);

const REPO_ROOT = dirname(dirname(fileURLToPath(import.meta.url)));
const ALLOWED_META_COMMANDS = new Set([
  "set",
  "if",
  "elif",
  "else",
  "endif",
  "echo",
  "q",
  "quit",
]);
const DANGEROUS_META_COMMAND =
  /\\(?:connect|c|i|ir|include|include_relative|copy|gexec|watch|o|out|write|edit|ef|ev|!)(?![A-Za-z0-9_])/;

const FORBIDDEN_ENV = Object.freeze([
  "NODE_OPTIONS",
  "NODE_PATH",
  "BASH_ENV",
  "ENV",
  "PSQLRC",
  "PGSYSCONFDIR",
  "PGSERVICE",
  "PGSERVICEFILE",
  "PGHOSTADDR",
  "PGOPTIONS",
  "PGPASSFILE",
  "PGTARGETSESSIONATTRS",
  "PGREQUIRESSL",
  "PGSSLCOMPRESSION",
  "PGSSLCERT",
  "PGSSLKEY",
  "PGSSLROOTCERT",
  "PGSSLPASSWORD",
  "PGSSLCRL",
  "PGSSLCRLDIR",
  "PGSSLSESSIONTICKETS",
  "PGSSLMODE",
  "PGGSSENCMODE",
  "PGGSSLIB",
  "PGKRBSRVNAME",
  "PGGSSDELEGATION",
  "PGCHANNELBINDING",
  "PGCLIENTENCODING",
  "PGTZ",
]);

function required(env, name) {
  const value = env[name];
  if (typeof value !== "string" || value.length === 0) {
    throw new Error(
      `${name} is required; refusing ambient or default connection settings.`,
    );
  }
  return value;
}

export function validateRehearsalTarget(env = process.env) {
  for (const name of FORBIDDEN_ENV) {
    if (typeof env[name] === "string" && env[name].length > 0) {
      throw new Error(
        `${name} is set; refusing ambiguous connection or process configuration.`,
      );
    }
  }

  const host = required(env, "PGHOST");
  const port = required(env, "PGPORT");
  const user = required(env, "PGUSER");
  const password = required(env, "PGPASSWORD");
  const database = required(env, "PGDATABASE");

  if (!ALLOWED_HOSTS.has(host)) {
    throw new Error(
      "PGHOST must be explicit loopback (127.0.0.1, localhost, or ::1).",
    );
  }
  if (!ALLOWED_PORTS.has(port)) {
    throw new Error("PGPORT must be 5432.");
  }
  if (user !== EXPECTED_USER) {
    throw new Error(`PGUSER must be ${EXPECTED_USER}.`);
  }
  if (database === MARKER_DATABASE || !DISPOSABLE_DATABASES.has(database)) {
    throw new Error(
      `PGDATABASE ${JSON.stringify(database)} is not in the disposable allowlist.`,
    );
  }

  return { host, port, user, database, password };
}

export function classifyServerAddress(address) {
  if (typeof address !== "string" || address.length === 0) return null;

  const normalized = address.toLowerCase();
  if (normalized === "::1" || /^127\./.test(normalized)) return "loopback";
  if (normalized.startsWith("::ffff:")) {
    const mapped = normalized.slice("::ffff:".length);
    if (isIP(mapped) === 4) return classifyServerAddress(mapped);
  }

  if (isIP(normalized) === 4) {
    const [first, second] = normalized.split(".").map(Number);
    if (first === 10) return "private";
    if (first === 172 && second >= 16 && second <= 31) return "private";
    if (first === 192 && second === 168) return "private";
    if (first === 169 && second === 254) return "private";
    return null;
  }

  if (isIP(normalized) === 6) {
    if (/^f[cd][0-9a-f]{0,3}:/.test(normalized)) return "private";
    if (/^fe[89ab][0-9a-f]{0,2}:/.test(normalized)) return "private";
    return null;
  }

  return null;
}

export function validateServerIdentity(
  identity,
  { expectedUser, expectedDatabase },
) {
  if (!identity || typeof identity !== "object") {
    throw new Error("could not read the actual server identity.");
  }

  const sessionUser = identity.sessionUser;
  const database = identity.database;
  const address = identity.address;
  const port = identity.port;
  const systemIdentifier = identity.systemIdentifier;

  if (sessionUser !== expectedUser) {
    throw new Error(
      `actual session user ${JSON.stringify(sessionUser)} does not match ${expectedUser}.`,
    );
  }
  if (database !== expectedDatabase) {
    throw new Error(
      `actual database ${JSON.stringify(database)} does not match ${expectedDatabase}.`,
    );
  }
  if (typeof port !== "string" || !/^\d+$/.test(port)) {
    throw new Error("could not read the actual server port.");
  }
  if (!/^\d+$/.test(String(systemIdentifier))) {
    throw new Error("could not read the PostgreSQL system identifier.");
  }

  const locality = classifyServerAddress(address);
  if (!locality) {
    throw new Error(
      `actual server address ${JSON.stringify(address)} is not loopback or private; refusing.`,
    );
  }

  return {
    sessionUser,
    database,
    address,
    port,
    systemIdentifier: String(systemIdentifier),
    locality,
  };
}

function psqlArgs(target, database, args) {
  return [
    "-X",
    "-w",
    "-q",
    "-A",
    "-t",
    "-F",
    "|",
    "-v",
    "ON_ERROR_STOP=1",
    "-h",
    target.host,
    "-p",
    target.port,
    "-U",
    target.user,
    "-d",
    database,
    ...args,
  ];
}

export function resolveExecutable(name) {
  const entries = (process.env.PATH ?? "")
    .split(delimiter)
    .map((entry) => entry.replace(/^"|"$/g, ""))
    .filter((entry) => entry.length > 0 && isAbsolute(entry));
  const extensions = process.platform === "win32"
    ? ["", ".exe", ".cmd", ".bat", ".com"]
    : [""];

  for (const entry of entries) {
    for (const extension of extensions) {
      const candidate = join(entry, `${name}${extension}`);
      try {
        if (statSync(candidate).isFile()) return candidate;
      } catch {
        continue;
      }
    }
  }
  return name;
}

export function requireExecutable(name) {
  const executable = resolveExecutable(name);
  if (!isAbsolute(executable)) {
    throw new Error(
      `${name} must be available on an absolute PATH entry; refusing ambiguous executable resolution.`,
    );
  }
  return executable;
}

export function requireUsableBash() {
  const candidates = [];
  if (process.platform === "win32") {
    for (const root of [
      process.env.ProgramFiles,
      process.env.ProgramW6432,
      process.env.LOCALAPPDATA
        ? join(process.env.LOCALAPPDATA, "Programs")
        : undefined,
    ]) {
      if (root) candidates.push(join(root, "Git", "bin", "bash.exe"));
    }
  }
  candidates.push("bash");

  for (const candidate of candidates) {
    const executable = isAbsolute(candidate)
      ? candidate
      : resolveExecutable(candidate);
    if (!isAbsolute(executable)) continue;
    try {
      if (!statSync(executable).isFile()) continue;
    } catch {
      continue;
    }
    const probe = spawnSync(executable, ["-c", "exit 0"], {
      stdio: "ignore",
      timeout: 5_000,
      windowsHide: true,
    });
    if (!probe.error && probe.status === 0) return executable;
  }

  throw new Error("bash must be available and runnable; refusing to continue.");
}

function buildPath(extraExecutables = []) {
  const directories = [];
  for (const executable of [
    resolveExecutable("psql"),
    resolveExecutable("bash"),
    process.execPath,
    ...extraExecutables,
  ]) {
    if (typeof executable === "string" && isAbsolute(executable)) {
      directories.push(dirname(executable));
    }
  }

  if (process.platform === "win32") {
    const systemRoot = process.env.SystemRoot ?? process.env.SYSTEMROOT;
    if (systemRoot) {
      directories.push(join(systemRoot, "System32"), systemRoot);
    }
  } else {
    directories.push("/usr/bin", "/bin");
  }

  return [...new Set(directories)].join(delimiter);
}

export function buildPsqlEnv(
  target,
  database,
  { extraExecutables = [] } = {},
) {
  const env = {
    PATH: buildPath(extraExecutables),
    PGHOST: target.host,
    PGPORT: target.port,
    PGUSER: target.user,
    PGPASSWORD: target.password,
    PGDATABASE: database,
    PGAPPNAME: "gifto-rehearsal-guard",
    PGCONNECT_TIMEOUT: "10",
    PGCLIENTENCODING: "UTF8",
    PGSSLMODE: "prefer",
  };

  for (const name of [
    "SystemRoot",
    "SYSTEMROOT",
    "WINDIR",
    "COMSPEC",
    "PATHEXT",
    "TEMP",
    "TMP",
    "TMPDIR",
    "HOME",
    "USERPROFILE",
    "LANG",
    "LC_ALL",
    "LC_CTYPE",
  ]) {
    const value = process.env[name];
    if (typeof value === "string" && value.length > 0) env[name] = value;
  }

  return env;
}

function runPsql(target, database, args) {
  const result = spawnSync(requireExecutable("psql"), psqlArgs(target, database, args), {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
    env: buildPsqlEnv(target, database),
    timeout: 15_000,
    windowsHide: true,
  });

  if (result.error) {
    throw new Error(
      "could not execute psql; ensure PostgreSQL client tools are available.",
    );
  }
  if (result.status !== 0) {
    const detail = (result.stderr ?? "")
      .trim()
      .split(/\r?\n/)
      .filter(Boolean)
      .pop();
    throw new Error(`psql failed${detail ? `: ${detail}` : ""}`);
  }
  return result.stdout ?? "";
}

function readConnectionIdentity(target, database) {
  const output = runPsql(target, database, [
    "-c",
    "select session_user, current_database(), host(inet_server_addr()), inet_server_port(), (pg_control_system()).system_identifier::text;",
  ]);
  const line = (output.trim().split(/\r?\n/)[0] ?? "").trim();
  const fields = line.split("|");
  if (fields.length !== 5) {
    throw new Error(`could not read the actual server identity for ${database}.`);
  }
  const [sessionUser, actualDatabase, address, port, systemIdentifier] = fields;
  return { sessionUser, database: actualDatabase, address, port, systemIdentifier };
}

function databaseExists(target, database) {
  const output = runPsql(target, "postgres", [
    "-c",
    `select 1 from pg_database where datname = '${database}';`,
  ]);
  return output.trim() === "1";
}

export function psqlMarkerCheck({ target }) {
  let output;
  try {
    output = runPsql(target, MARKER_DATABASE, [
      "-c",
      `select session_user, current_database(), host(inet_server_addr()), inet_server_port(), (pg_control_system()).system_identifier::text, marker from ops.rehearsal_marker where marker = '${MARKER_VALUE}' limit 1;`,
    ]);
  } catch (error) {
    if (
      /could not execute psql|must be available on an absolute PATH entry/.test(
        error.message,
      )
    ) {
      throw error;
    }
    throw new Error(
      `rehearsal marker is missing or unreadable; provision ${MARKER_DATABASE} with --confirm.`,
    );
  }

  const line = (output.trim().split(/\r?\n/)[0] ?? "").trim();
  if (!line) return null;
  const fields = line.split("|");
  if (fields.length !== 6) {
    throw new Error("could not parse the rehearsal marker record.");
  }
  const [sessionUser, database, address, port, systemIdentifier, marker] = fields;
  return {
    identity: { sessionUser, database, address, port, systemIdentifier },
    marker,
  };
}

export function validateMarkerEvidence(target, probe) {
  if (!probe) {
    throw new Error(
      `rehearsal marker is missing; provision ${MARKER_DATABASE} with --confirm.`,
    );
  }
  if (probe.marker !== MARKER_VALUE) {
    throw new Error(
      `rehearsal marker is missing or wrong; expected ${MARKER_VALUE}.`,
    );
  }

  return validateServerIdentity(probe.identity, {
    expectedUser: target.user,
    expectedDatabase: MARKER_DATABASE,
  });
}

function assertSameServer(label, expected, actual) {
  for (const field of ["address", "port", "systemIdentifier"]) {
    if (expected[field] !== actual[field]) {
      throw new Error(`${label} (${field}); refusing.`);
    }
  }
}

export function validateTargetEvidence(target, markerIdentity, targetIdentity) {
  if (!targetIdentity) {
    throw new Error(`target database ${target.database} does not exist.`);
  }

  const identity = validateServerIdentity(targetIdentity, {
    expectedUser: target.user,
    expectedDatabase: target.database,
  });
  assertSameServer(
    "control and target connections reached different Postgres servers",
    markerIdentity,
    identity,
  );
  return identity;
}

export async function assertRehearsalTarget({
  env = process.env,
  requireTarget = true,
} = {}) {
  const target = validateRehearsalTarget(env);
  const markerProbe = psqlMarkerCheck({ target });
  const markerIdentity = validateMarkerEvidence(target, markerProbe);

  if (!databaseExists(target, target.database)) {
    if (requireTarget) {
      throw new Error(
        `target database ${target.database} does not exist; create it first.`,
      );
    }
    return { ...target, serverIdentity: markerIdentity };
  }

  const targetIdentity = readConnectionIdentity(target, target.database);
  validateTargetEvidence(target, markerIdentity, targetIdentity);
  return { ...target, serverIdentity: markerIdentity };
}

export function provisionRehearsalMarker({
  env = process.env,
  confirm = false,
} = {}) {
  if (env.GIFTO_REHEARSAL_PROVISION !== "yes") {
    throw new Error(
      "GIFTO_REHEARSAL_PROVISION=yes is required to provision the marker.",
    );
  }
  if (confirm !== true) {
    throw new Error(
      "--confirm is required to provision the rehearsal marker.",
    );
  }

  const target = validateRehearsalTarget(env);
  const adminIdentity = validateServerIdentity(
    readConnectionIdentity(target, "postgres"),
    { expectedUser: target.user, expectedDatabase: "postgres" },
  );

  if (databaseExists(target, target.database)) {
    const targetIdentity = validateServerIdentity(
      readConnectionIdentity(target, target.database),
      { expectedUser: target.user, expectedDatabase: target.database },
    );
    assertSameServer(
      "provisioning and target connections reached different Postgres servers",
      adminIdentity,
      targetIdentity,
    );
  }

  if (!databaseExists(target, MARKER_DATABASE)) {
    runPsql(target, "postgres", [
      "-c",
      `create database "${MARKER_DATABASE}";`,
    ]);
  }

  const markerDatabaseIdentity = validateServerIdentity(
    readConnectionIdentity(target, MARKER_DATABASE),
    { expectedUser: target.user, expectedDatabase: MARKER_DATABASE },
  );
  assertSameServer(
    "provisioning and marker connections reached different Postgres servers",
    adminIdentity,
    markerDatabaseIdentity,
  );

  runPsql(target, MARKER_DATABASE, [
    "-c",
    `create schema if not exists ops; create table if not exists ops.rehearsal_marker (marker text primary key, created_at timestamptz not null default now()); insert into ops.rehearsal_marker (marker) values ('${MARKER_VALUE}') on conflict (marker) do nothing;`,
  ]);

  const markerProbe = psqlMarkerCheck({ target });
  const markerIdentity = validateMarkerEvidence(target, markerProbe);
  assertSameServer(
    "provisioning and marker connections reached different Postgres servers",
    adminIdentity,
    markerIdentity,
  );

  return {
    markerDatabase: MARKER_DATABASE,
    marker: MARKER_VALUE,
    serverIdentity: markerIdentity,
  };
}

export function assertSafeSqlSource(source, label = "SQL input") {
  const lines = String(source).split(/\r?\n/);

  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index];
    const location = `${label}:${index + 1}`;
    const meta = line.match(/^\s*\\([A-Za-z!]+)/);

    if (meta) {
      const command = meta[1].toLowerCase();
      if (!ALLOWED_META_COMMANDS.has(command)) {
        throw new Error(
          `unsafe psql meta-command \\${command} at ${location}; refusing to run.`,
        );
      }
      if (line.includes("`")) {
        throw new Error(
          `backtick shell substitution in psql meta-command at ${location}; refusing to run.`,
        );
      }
    }

    const dangerous = line.match(DANGEROUS_META_COMMAND);
    if (dangerous) {
      throw new Error(
        `unsafe psql meta-command ${dangerous[0]} at ${location}; refusing to run.`,
      );
    }
  }
}

export function assertSafeSqlFile(file) {
  const resolved = resolve(REPO_ROOT, file);
  let source;
  try {
    source = readFileSync(resolved, "utf8");
  } catch {
    throw new Error(`could not read SQL file ${resolved}.`);
  }
  assertSafeSqlSource(source, resolved);
  return resolved;
}

export function assertForwardMigration(file) {
  if (basename(file).toLowerCase().includes("rollback")) {
    throw new Error(
      `rollback SQL must not be applied as a forward migration: ${file}.`,
    );
  }
  return file;
}

export function validateSuitePath(input, { root = REPO_ROOT } = {}) {
  if (typeof input !== "string" || input.length === 0) {
    throw new Error("suite path is required.");
  }

  let testsRoot;
  let candidate;
  try {
    testsRoot = realpathSync(join(root, "supabase", "tests"));
    candidate = realpathSync(resolve(root, input));
  } catch {
    throw new Error(`suite path does not exist: ${input}.`);
  }

  const relativePath = relative(testsRoot, candidate);
  if (
    relativePath.length === 0 ||
    relativePath === ".." ||
    relativePath.startsWith(`..${sep}`) ||
    isAbsolute(relativePath)
  ) {
    throw new Error(`suite path is outside supabase/tests: ${input}.`);
  }
  if (dirname(candidate) !== testsRoot) {
    throw new Error(
      `suite path must be a direct child of supabase/tests: ${input}.`,
    );
  }
  if (!candidate.toLowerCase().endsWith("_test.sql")) {
    throw new Error(`suite path must end in _test.sql: ${input}.`);
  }
  try {
    if (!statSync(candidate).isFile()) throw new Error();
  } catch {
    throw new Error(`suite path is not a file: ${input}.`);
  }

  return candidate;
}

export function isMainModule(metaUrl, argv1) {
  if (!argv1) return false;
  try {
    return realpathSync(fileURLToPath(metaUrl)) === realpathSync(argv1);
  } catch {
    return false;
  }
}

const isMain = isMainModule(import.meta.url, process.argv[1]);
if (isMain) {
  const args = process.argv.slice(2);
  const mode = args[0] ?? "--check";
  const usage =
    "usage: rehearsal-target-guard.mjs [--check|--provision-marker --confirm|--check-sql <file>|--check-suite <file>]";

  try {
    if (mode === "--check") {
      if (args.length !== 1) throw new Error(usage);
      await assertRehearsalTarget({ env: process.env });
      console.log("rehearsal guard: target accepted");
    } else if (mode === "--provision-marker") {
      if (args.length !== 2 || args[1] !== "--confirm") {
        throw new Error(usage);
      }
      provisionRehearsalMarker({ env: process.env, confirm: true });
      console.log(`rehearsal guard: marker provisioned in ${MARKER_DATABASE}`);
    } else if (mode === "--check-sql") {
      if (args.length !== 2) throw new Error(usage);
      assertSafeSqlFile(args[1]);
      console.log("rehearsal guard: SQL file accepted");
    } else if (mode === "--check-suite") {
      if (args.length !== 2) throw new Error(usage);
      console.log(validateSuitePath(args[1]));
    } else {
      throw new Error(usage);
    }
  } catch (error) {
    console.error(`rehearsal guard: ${error.message}`);
    process.exit(2);
  }
}
