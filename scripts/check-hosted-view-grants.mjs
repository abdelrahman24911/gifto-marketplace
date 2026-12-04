const EXPECTED_VIEWS = [
  "vendor_order_summaries",
  "vendor_order_details",
  "vendor_cod_remittances",
  "vendor_cod_balances",
  "vendor_cod_reconciliation",
];

const WRITE_PRIVILEGES = [
  "INSERT",
  "UPDATE",
  "DELETE",
  "TRUNCATE",
  "REFERENCES",
  "TRIGGER",
  "MAINTAIN",
];

function readProjectRef() {
  const args = process.argv.slice(2);
  const index = args.indexOf("--project-ref");
  if (index >= 0) return args[index + 1];
  return process.env.GIFTO_HOSTED_PROJECT_REF;
}

function buildQuery() {
  const viewList = EXPECTED_VIEWS.map((view) => `'${view}'`).join(", ");
  const effectivePrivileges = ["SELECT", ...WRITE_PRIVILEGES]
    .map(
      (privilege) =>
        `has_table_privilege('authenticated', c.oid, '${privilege}') as effective_${privilege.toLowerCase()}`,
    )
    .join(",\n  ");

  return `
select
  c.relname as view_name,
  pg_relation_is_updatable(c.oid, true) as updatable_mask,
  ${effectivePrivileges},
  coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'privilege', acl.privilege_type,
        'grantable', acl.is_grantable
      )
      order by acl.privilege_type
    )
    from aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) acl
    join pg_roles r on r.oid = acl.grantee
    where r.rolname = 'authenticated'
  ), '[]'::jsonb) as authenticated_direct_grants,
  coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'column', a.attname,
        'privilege', acl.privilege_type,
        'grantable', acl.is_grantable
      )
      order by a.attname, acl.privilege_type
    )
    from pg_attribute a
    cross join lateral aclexplode(a.attacl) acl
    join pg_roles r on r.oid = acl.grantee
    where a.attrelid = c.oid
      and a.attnum > 0
      and not a.attisdropped
      and r.rolname = 'authenticated'
  ), '[]'::jsonb) as authenticated_column_grants
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind = 'v'
  and c.relname in (${viewList})
order by c.relname;
`;
}

async function main() {
  if (process.argv.includes("--help")) {
    console.log(
      "Usage: SUPABASE_ACCESS_TOKEN=... [GIFTO_HOSTED_PROJECT_REF=...] node scripts/check-hosted-view-grants.mjs [--project-ref <ref>]",
    );
    return;
  }

  const projectRef = readProjectRef();
  const token = process.env.SUPABASE_ACCESS_TOKEN;
  if (!projectRef || !token) {
    console.error(
      "Missing GIFTO_HOSTED_PROJECT_REF (or --project-ref) or SUPABASE_ACCESS_TOKEN.",
    );
    process.exitCode = 2;
    return;
  }

  const response = await fetch(
    `https://api.supabase.com/v1/projects/${encodeURIComponent(projectRef)}/database/query`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ query: buildQuery() }),
    },
  );

  const text = await response.text();
  if (!response.ok) {
    console.error(
      `Hosted view-grant check failed to query project ${projectRef}: HTTP ${response.status} ${text.replace(/\s+/g, " ").slice(0, 400)}`,
    );
    process.exitCode = 1;
    return;
  }

  let rows;
  try {
    rows = JSON.parse(text);
  } catch {
    console.error("Hosted view-grant check received a non-JSON response.");
    process.exitCode = 1;
    return;
  }

  if (!Array.isArray(rows)) {
    console.error("Hosted view-grant check expected an array of grant rows.");
    process.exitCode = 1;
    return;
  }

  const rowsByView = new Map(rows.map((row) => [row.view_name, row]));
  const failures = [];

  for (const view of EXPECTED_VIEWS) {
    const row = rowsByView.get(view);
    if (!row) {
      failures.push(`${view}: view missing or not readable`);
      continue;
    }

    if (row.effective_select !== true) {
      failures.push(`${view}: authenticated lacks SELECT`);
    }

    for (const privilege of WRITE_PRIVILEGES) {
      if (row[`effective_${privilege.toLowerCase()}`] === true) {
        failures.push(`${view}: authenticated has effective ${privilege}`);
      }
    }

    const directGrants = Array.isArray(row.authenticated_direct_grants)
      ? row.authenticated_direct_grants
      : [];
    const unexpectedGrants = directGrants.filter(
      (grant) => grant.privilege !== "SELECT" || grant.grantable === true,
    );
    if (unexpectedGrants.length > 0) {
      failures.push(
        `${view}: authenticated direct grants are ${JSON.stringify(directGrants)}, expected only SELECT without grant option`,
      );
    }

    const selectGrants = directGrants.filter(
      (grant) => grant.privilege === "SELECT" && grant.grantable !== true,
    );
    if (selectGrants.length !== 1) {
      failures.push(
        `${view}: expected exactly one direct SELECT grant, found ${selectGrants.length}`,
      );
    }

    const columnGrants = Array.isArray(row.authenticated_column_grants)
      ? row.authenticated_column_grants
      : [];
    if (columnGrants.length > 0) {
      failures.push(
        `${view}: authenticated column grants are ${JSON.stringify(columnGrants)}, expected none`,
      );
    }

    console.log(
      `${view}: updatable_mask=${row.updatable_mask}, direct=${JSON.stringify(directGrants)}, columns=${JSON.stringify(columnGrants)}`,
    );
  }

  if (failures.length > 0) {
    for (const failure of failures) {
      console.error(`FAIL: ${failure}`);
    }
    console.error(
      `Hosted view-grant check failed with ${failures.length} issue(s).`,
    );
    process.exitCode = 1;
    return;
  }

  console.log(
    `OK: ${EXPECTED_VIEWS.length} vendor views grant authenticated SELECT only, with no write privileges.`,
  );
}

await main();
