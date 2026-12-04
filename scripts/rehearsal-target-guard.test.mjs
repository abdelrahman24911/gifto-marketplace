import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import {
  MARKER_DATABASE,
  MARKER_VALUE,
  assertForwardMigration,
  assertRehearsalTarget,
  assertSafeSqlFile,
  assertSafeSqlSource,
  buildPsqlEnv,
  classifyServerAddress,
  isMainModule,
  provisionRehearsalMarker,
  validateMarkerEvidence,
  validateRehearsalTarget,
  validateServerIdentity,
  validateSuitePath,
  validateTargetEvidence,
} from "./rehearsal-target-guard.mjs";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const PASSWORD = "guard-test-password";
const BAD_ENV_NAMES = [
  "NODE_OPTIONS",
  "NODE_PATH",
  "BASH_ENV",
  "PSQLRC",
  "PGSYSCONFDIR",
  "PGSERVICE",
  "PGSERVICEFILE",
  "PGHOSTADDR",
  "PGOPTIONS",
  "PGPASSFILE",
  "PGTARGETSESSIONATTRS",
  "PGREQUIRESSL",
  "PGSSLROOTCERT",
  "PGSSLMODE",
  "PGGSSENCMODE",
  "PGCHANNELBINDING",
  "PGCLIENTENCODING",
  "PGTZ",
];

function baseEnv(overrides = {}) {
  return {
    PGHOST: "127.0.0.1",
    PGPORT: "5432",
    PGUSER: "postgres",
    PGPASSWORD: PASSWORD,
    PGDATABASE: "gifto_rls_test",
    ...overrides,
  };
}

function serverIdentity(overrides = {}) {
  return {
    sessionUser: "postgres",
    database: "gifto_rls_test",
    address: "127.0.0.1",
    port: "5432",
    systemIdentifier: "123456789",
    ...overrides,
  };
}

function markerProbe(overrides = {}) {
  return {
    identity: serverIdentity({ database: MARKER_DATABASE, ...overrides }),
    marker: MARKER_VALUE,
  };
}

function noPassword(error) {
  assert.ok(!error.message.includes(PASSWORD));
  return true;
}

async function rejectBeforeProbe(env, pattern) {
  let probed = false;
  await assert.rejects(
    () =>
      assertRehearsalTarget({
        env,
        markerCheck: () => {
          probed = true;
          return markerProbe();
        },
      }),
    (error) => {
      assert.match(error.message, pattern);
      return noPassword(error);
    },
  );
  assert.equal(probed, false);
}

test("accepts explicit loopback target with matching local server evidence", () => {
  const target = validateRehearsalTarget(baseEnv());
  const markerIdentity = validateMarkerEvidence(target, markerProbe());
  const targetIdentity = validateTargetEvidence(
    target,
    markerIdentity,
    serverIdentity(),
  );

  assert.equal(target.host, "127.0.0.1");
  assert.equal(target.database, "gifto_rls_test");
  assert.equal(markerIdentity.locality, "loopback");
  assert.equal(targetIdentity.locality, "loopback");
});

test("classifies only loopback and private server addresses as local", () => {
  assert.equal(classifyServerAddress("127.0.0.1"), "loopback");
  assert.equal(classifyServerAddress("127.12.34.56"), "loopback");
  assert.equal(classifyServerAddress("::1"), "loopback");
  assert.equal(classifyServerAddress("10.1.2.3"), "private");
  assert.equal(classifyServerAddress("172.16.0.1"), "private");
  assert.equal(classifyServerAddress("172.31.255.255"), "private");
  assert.equal(classifyServerAddress("192.168.1.1"), "private");
  assert.equal(classifyServerAddress("169.254.1.1"), "private");
  assert.equal(classifyServerAddress("fc00::1"), "private");
  assert.equal(classifyServerAddress("fd12::1"), "private");
  assert.equal(classifyServerAddress("fe80::1"), "private");
  assert.equal(classifyServerAddress("::ffff:192.168.1.1"), "private");
  assert.equal(classifyServerAddress("172.32.0.1"), null);
  assert.equal(classifyServerAddress("203.0.113.10"), null);
  assert.equal(classifyServerAddress("8.8.8.8"), null);
  assert.equal(classifyServerAddress("not-an-address"), null);
});

test("rejects a public actual server address", () => {
  assert.throws(
    () =>
      validateServerIdentity(serverIdentity({ address: "203.0.113.10" }), {
        expectedUser: "postgres",
        expectedDatabase: "gifto_rls_test",
      }),
    (error) => {
      assert.match(error.message, /not loopback or private/);
      return noPassword(error);
    },
  );
});

test("rejects production-like and staging-like hosts before probing", async () => {
  await rejectBeforeProbe(
    baseEnv({ PGHOST: "db.prod.example.com" }),
    /explicit loopback/,
  );
  await rejectBeforeProbe(
    baseEnv({ PGHOST: "staging-db.example.com" }),
    /explicit loopback/,
  );
});

test("rejects an unexpected port before probing", async () => {
  await rejectBeforeProbe(baseEnv({ PGPORT: "6543" }), /PGPORT must be 5432/);
});

test("rejects a PGUSER other than postgres before probing", async () => {
  await rejectBeforeProbe(
    baseEnv({ PGUSER: "someone_else" }),
    /PGUSER must be postgres/,
  );
});

test("rejects a database outside the disposable allowlist before probing", async () => {
  await rejectBeforeProbe(
    baseEnv({ PGDATABASE: "gifto_prod" }),
    /disposable allowlist/,
  );
  await rejectBeforeProbe(
    baseEnv({ PGDATABASE: MARKER_DATABASE }),
    /disposable allowlist/,
  );
});

test("rejects missing host, port, user, password, or database configuration", async () => {
  for (const name of ["PGHOST", "PGPORT", "PGUSER", "PGPASSWORD", "PGDATABASE"]) {
    const env = baseEnv();
    delete env[name];
    await rejectBeforeProbe(env, new RegExp(`${name} is required`));
  }
});

test("rejects ambiguous connection and process configuration", async () => {
  for (const name of BAD_ENV_NAMES) {
    await rejectBeforeProbe(baseEnv({ [name]: "configured" }), new RegExp(name));
  }
});

test("does not expose or honor a caller-injected marker callback", async () => {
  const source = readFileSync(
    join(ROOT, "scripts/rehearsal-target-guard.mjs"),
    "utf8",
  );
  assert.ok(!source.includes("markerCheck"));

  await rejectBeforeProbe(
    baseEnv({ PGHOST: "db.prod.example.com" }),
    /explicit loopback/,
  );
});

test("rejects missing and malformed marker evidence", () => {
  const target = validateRehearsalTarget(baseEnv());

  assert.throws(
    () => validateMarkerEvidence(target, null),
    (error) => {
      assert.match(error.message, /marker is missing/);
      return noPassword(error);
    },
  );
  assert.throws(
    () => validateMarkerEvidence(target, { ...markerProbe(), marker: "wrong" }),
    (error) => {
      assert.match(error.message, /marker is missing or wrong/);
      return noPassword(error);
    },
  );
  assert.throws(
    () =>
      validateMarkerEvidence(target, {
        ...markerProbe({ sessionUser: "someone_else" }),
      }),
    /session user/,
  );
  assert.throws(
    () => validateMarkerEvidence(target, markerProbe({ database: "postgres" })),
    /actual database/,
  );
  assert.throws(
    () => validateMarkerEvidence(target, markerProbe({ port: "" })),
    /server port/,
  );
  assert.throws(
    () => validateMarkerEvidence(target, markerProbe({ systemIdentifier: "x" })),
    /system identifier/,
  );
});

test("rejects control and target connections that reach different servers", () => {
  const target = validateRehearsalTarget(baseEnv());
  const markerIdentity = validateMarkerEvidence(target, markerProbe());

  for (const overrides of [
    { address: "10.0.0.5" },
    { port: "5433" },
    { systemIdentifier: "987654321" },
  ]) {
    assert.throws(
      () =>
        validateTargetEvidence(
          target,
          markerIdentity,
          serverIdentity(overrides),
        ),
      /different Postgres servers/,
    );
  }
});

test("rejects a target database with the wrong name or no identity", () => {
  const target = validateRehearsalTarget(baseEnv());
  const markerIdentity = validateMarkerEvidence(target, markerProbe());

  assert.throws(
    () =>
      validateTargetEvidence(
        target,
        markerIdentity,
        serverIdentity({ database: "postgres" }),
      ),
    /actual database/,
  );
  assert.throws(
    () => validateTargetEvidence(target, markerIdentity, null),
    /does not exist/,
  );
});

test("provisioning requires both the environment opt-in and explicit confirmation", () => {
  assert.throws(
    () => provisionRehearsalMarker({ env: baseEnv() }),
    (error) => {
      assert.match(error.message, /GIFTO_REHEARSAL_PROVISION=yes/);
      return noPassword(error);
    },
  );
  assert.throws(
    () =>
      provisionRehearsalMarker({
        env: baseEnv({ GIFTO_REHEARSAL_PROVISION: "yes" }),
      }),
    /--confirm/,
  );
});

test("provisioning validates the target before probing", () => {
  assert.throws(
    () =>
      provisionRehearsalMarker({
        env: baseEnv({
          GIFTO_REHEARSAL_PROVISION: "yes",
          PGHOST: "db.prod.example.com",
        }),
        confirm: true,
      }),
    (error) => {
      assert.match(error.message, /explicit loopback/);
      return noPassword(error);
    },
  );
});

test("buildPsqlEnv omits ambiguous and process-injection variables", () => {
  const target = validateRehearsalTarget(baseEnv());
  const previous = {
    NODE_OPTIONS: process.env.NODE_OPTIONS,
    PSQLRC: process.env.PSQLRC,
    PGSYSCONFDIR: process.env.PGSYSCONFDIR,
    PGSERVICE: process.env.PGSERVICE,
  };

  try {
    process.env.NODE_OPTIONS = "--require=evil";
    process.env.PSQLRC = "/tmp/evil-psqlrc";
    process.env.PGSYSCONFDIR = "/tmp/evil";
    process.env.PGSERVICE = "evil";

    const env = buildPsqlEnv(target, "gifto_rls_test", {
      extraExecutables: ["/opt/gifto-tools/node"],
    });

    assert.equal(env.PGHOST, "127.0.0.1");
    assert.equal(env.PGPORT, "5432");
    assert.equal(env.PGUSER, "postgres");
    assert.equal(env.PGPASSWORD, PASSWORD);
    assert.equal(env.PGDATABASE, "gifto_rls_test");
    assert.equal(env.PGSSLMODE, "prefer");
    for (const name of [
      "NODE_OPTIONS",
      "NODE_PATH",
      "BASH_ENV",
      "PSQLRC",
      "PGSYSCONFDIR",
      "PGSERVICE",
      "PGSERVICEFILE",
      "PGHOSTADDR",
      "PGOPTIONS",
      "PGPASSFILE",
      "PGTARGETSESSIONATTRS",
    ]) {
      assert.equal(env[name], undefined, `${name} must not be inherited`);
    }
    assert.ok(!env.PATH.includes("evil"));
  } finally {
    for (const [name, value] of Object.entries(previous)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
  }
});

test("rejects dangerous psql meta-commands in SQL", () => {
  for (const sql of [
    "\\connect postgres",
    "\\c postgres",
    "\\i /tmp/other.sql",
    "\\ir /tmp/other.sql",
    "\\include /tmp/other.sql",
    "\\! echo unsafe",
    "\\copy public.orders to '/tmp/orders.csv'",
    "\\gexec",
    "\\watch 1",
    "\\o /tmp/out.txt",
    "\\out /tmp/out.txt",
    "\\write /tmp/out.txt",
    "\\edit",
    "select 1; \\connect postgres",
  ]) {
    assert.throws(
      () => assertSafeSqlSource(sql, "fixture.sql"),
      /unsafe psql meta-command/,
      sql,
    );
  }

  assert.throws(
    () => assertSafeSqlSource("\\pset format csv", "fixture.sql"),
    /unsafe psql meta-command/,
  );
  assert.throws(
    () => assertSafeSqlSource("\\set x `whoami`", "fixture.sql"),
    /backtick shell substitution/,
  );
});

test("rejects rollback SQL as a forward migration", () => {
  assert.throws(
    () => assertForwardMigration("supabase/migrations/073_example_rollback.sql"),
    /rollback/,
  );
  assert.equal(
    assertForwardMigration("supabase/migrations/073_example.sql"),
    "supabase/migrations/073_example.sql",
  );
});

test("accepts the existing SQL meta-commands used by the suites", () => {
  assert.ok(
    assertSafeSqlFile(
      join(ROOT, "supabase/tests/concurrency_parent_status_test.sql"),
    ),
  );
  assert.ok(assertSafeSqlFile(join(ROOT, "supabase/tests/rls_orders_test.sql")));
  assert.ok(assertSafeSqlFile(join(ROOT, "scripts/auth-emulation.sql")));
});

test("restricts suite paths to files under supabase/tests ending in _test.sql", (t) => {
  assert.equal(
    validateSuitePath(join(ROOT, "supabase/tests/rls_orders_test.sql")),
    realpathSync(join(ROOT, "supabase/tests/rls_orders_test.sql")),
  );
  assert.throws(
    () => validateSuitePath("scripts/auth-emulation.sql"),
    /outside supabase\/tests/,
  );
  assert.throws(
    () => validateSuitePath("supabase/tests/storage_stub.sql"),
    /must end in _test.sql/,
  );
  assert.throws(
    () => validateSuitePath("supabase/tests/missing_test.sql"),
    /does not exist/,
  );

  const fixtureRoot = mkdtempSync(join(tmpdir(), "gifto-suite-path-"));
  try {
    mkdirSync(join(fixtureRoot, "supabase", "tests", "nested"), { recursive: true });
    writeFileSync(
      join(fixtureRoot, "supabase", "tests", "nested", "nested_test.sql"),
      "select 1;\n",
    );
    assert.throws(
      () =>
        validateSuitePath("supabase/tests/nested/nested_test.sql", {
          root: fixtureRoot,
        }),
      /direct child of supabase\/tests/,
    );
    const outside = join(fixtureRoot, "outside_test.sql");
    writeFileSync(outside, "select 1;\n");
    try {
      symlinkSync(outside, join(fixtureRoot, "supabase", "tests", "link_test.sql"), "file");
    } catch {
      t.skip("filesystem symlinks are unavailable");
      return;
    }
    assert.throws(
      () =>
        validateSuitePath("supabase/tests/link_test.sql", {
          root: fixtureRoot,
        }),
      /outside supabase\/tests/,
    );
  } finally {
    rmSync(fixtureRoot, { recursive: true, force: true });
  }
});

test("detects the real main module for direct and symlinked invocation", (t) => {
  assert.equal(isMainModule(import.meta.url, fileURLToPath(import.meta.url)), true);
  assert.equal(
    isMainModule(
      import.meta.url,
      join(ROOT, "scripts", "rehearsal-target-guard.mjs"),
    ),
    false,
  );

  const fixtureRoot = mkdtempSync(join(tmpdir(), "gifto-guard-cli-"));
  try {
    const link = join(fixtureRoot, "guard-link.mjs");
    try {
      symlinkSync(
        join(ROOT, "scripts", "rehearsal-target-guard.mjs"),
        link,
        "file",
      );
    } catch {
      t.skip("filesystem symlinks are unavailable");
      return;
    }

    const result = spawnSync(process.execPath, [link, "--not-a-mode"], {
      encoding: "utf8",
    });
    assert.equal(result.status, 2);
    assert.match(result.stderr, /usage: rehearsal-target-guard/);
  } finally {
    rmSync(fixtureRoot, { recursive: true, force: true });
  }
});

function lineIndex(source, pattern) {
  const index = source
    .split(/\r?\n/)
    .findIndex((line) => pattern.test(line));
  assert.ok(index >= 0, `expected a line matching ${pattern}`);
  return index;
}

test("all runners guard and preflight SQL before destructive work", () => {
  const shell = readFileSync(join(ROOT, "scripts/run-rls-suites.sh"), "utf8");
  const shellGuard = lineIndex(
    shell,
    /rehearsal-target-guard\.mjs" --check$/,
  );
  const shellSqlPreflight = lineIndex(shell, /^\s*guard_sql "\$file"$/);
  const shellDestructive = lineIndex(shell, /drop schema if exists public cascade/);
  assert.ok(shellGuard < shellSqlPreflight);
  assert.ok(shellSqlPreflight < shellDestructive);
  assert.match(shell, /-X/);

  for (const runner of [
    "scripts/run-parent-status-concurrency.mjs",
    "scripts/run-settlement-concurrency.mjs",
  ]) {
    const source = readFileSync(join(ROOT, runner), "utf8");
    const guard = lineIndex(source, /^\s*target = await assertRehearsalTarget\(/);
    const preflight = lineIndex(source, /^\s*for \(const file of sqlFiles\) assertSafeSqlFile\(file\);/);
    const dropdb = lineIndex(source, /requireExecutable\("dropdb"\)/);
    const createdb = lineIndex(source, /requireExecutable\("createdb"\)/);
    const firstPsql = lineIndex(source, /^\s*const hasAuth = await psql\(/);

    assert.ok(guard < preflight, `${runner}: guard before SQL preflight`);
    assert.ok(preflight < dropdb, `${runner}: SQL preflight before dropdb`);
    assert.ok(preflight < createdb, `${runner}: SQL preflight before createdb`);
    assert.ok(guard < firstPsql, `${runner}: guard before psql`);
    assert.match(source, /"-X"/);
  }
});

test("CI provisions the marker explicitly and uses no-psqlrc psql calls", () => {
  const ci = readFileSync(join(ROOT, ".github/workflows/ci.yml"), "utf8");
  const rls = ci.slice(ci.indexOf("\n  rls:"));
  assert.match(rls, /actions\/setup-node@v4/);
  assert.match(rls, /--provision-marker --confirm/);

  for (const line of ci.split(/\r?\n/)) {
    if (line.includes("psql") && !line.trimStart().startsWith("#")) {
      assert.match(line, /psql -X/, line);
    }
  }
});

test("legacy destructive scripts refuse before any database command", () => {
  for (const script of [
    "scripts/backup-drill.sh",
    "scripts/rehearse-c1.sh",
  ]) {
    const source = readFileSync(join(ROOT, script), "utf8");
    const refusal = lineIndex(
      source,
      /retired pending rehearsal-guard integration; refusing to run/,
    );
    const firstDatabaseCommand = lineIndex(
      source,
      /^\s*(?:dropdb|createdb|psql)\b/,
    );
    assert.ok(
      refusal < firstDatabaseCommand,
      `${script}: refusal must precede database commands`,
    );
  }
});

test("legacy destructive scripts exit without a database when run", (t) => {
  const candidates = ["bash"];
  if (process.platform === "win32") {
    for (const root of [process.env.ProgramFiles, process.env.ProgramW6432]) {
      if (root) candidates.push(join(root, "Git", "bin", "bash.exe"));
    }
  }

  const bash = candidates.find((candidate) => {
    const probe = spawnSync(candidate, ["-c", "exit 0"], { encoding: "utf8" });
    return !probe.error && probe.status === 0;
  });
  if (!bash) {
    t.skip("a usable bash is unavailable");
    return;
  }

  for (const script of [
    "scripts/backup-drill.sh",
    "scripts/rehearse-c1.sh",
  ]) {
    const result = spawnSync(bash, [join(ROOT, script)], {
      encoding: "utf8",
    });
    assert.equal(result.status, 2, script);
    assert.match(result.stderr, /retired pending rehearsal-guard integration/);
  }
});
