# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Homelab infrastructure as code, managed with OpenTofu. Two cloud providers: Scaleway (DNS, object storage, IAM, Transactional Email) and Hetzner Cloud (Storage Box, SSH keys). The single domain is `shrimphouse.xyz`.

## Commands

All OpenTofu work needs credentials, which come from the Nix dev shell:

```sh
nix develop   # prompts for Scaleway access/secret key and Hetzner Cloud token
```

The shell hook exports `SCW_ACCESS_KEY`/`SCW_SECRET_KEY`, mirrors them into `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` (the S3 backend uses the same Scaleway keys), and exports `HCLOUD_TOKEN`.

It also exports `TF_INPUT=0`, so running OpenTofu without `with-secrets` fails immediately instead of
waiting at an "Enter a value:" prompt for the two secret variables. The apply confirmation still
prompts, but `tofu init -migrate-state` needs `TF_INPUT=1` — and `-input=true` does **not** override
the environment variable.

```sh
cd tofu
tofu fmt -recursive       # formatting — run before committing
tofu validate             # offline-ish syntax/type check
tofu plan
tofu apply
tofu output -json iam_secret_keys | jq -r '.["tem-immich"]'   # read one service's secret
```

OpenTofu commands additionally need the Storage Box passwords, which the `with-secrets` wrapper
materialises for exactly one command (YubiKey required):

```sh
with-secrets tofu plan
with-secrets fish    # a session, if one decrypt should cover several commands
```

The cleartext lands in tmpfs and is symlinked into `tofu/` as `secrets.auto.tfvars.json`, so it is
auto-loaded with no `-var-file`, and both are removed when the command exits. Decrypting by hand
still works and is documented in [README](README.md#without-the-wrapper), but it writes cleartext to
btrfs, where `shred` cannot reliably erase it.

There is no test suite; `tofu fmt`, `tofu validate`, and `tofu plan` are the full feedback loop.

Entering the dev shell installs pre-commit hooks (`cachix/git-hooks.nix`). They run `tofu fmt`, the
Nix linters, `ripsecrets`/`detect-private-keys`, and two hooks that refuse to commit
`terraform.tfvars`, any `*.tfstate`, a decrypted `secrets.auto.tfvars.json`, or a `*.sops.*` file
that is not actually encrypted — `.gitignore` alone is advisory, and those files hold passwords that
no pattern-based scanner recognises. Commit messages are checked by `convco`.
Run everything at once with `nix build .#checks.x86_64-linux.pre-commit`.

## Two separate root modules

- `tofu/` — the main root module. Remote state in the `infra-tofu-state` Scaleway bucket (`nl-ams`), configured in [backend.tf](tofu/backend.tf). Runs with the `infra-opentofu` application credentials.
- `tofu/bootstrap/` — a standalone root module with **local state** (gitignored, so applying it is effectively one-shot). It creates the `infra-opentofu` IAM application, its policy, and its API key. Apply it with a *personal* Scaleway key, not the `infra-opentofu` key. On the very first run nothing
else exists yet; afterwards the reason is self-reference — `infra-opentofu` does hold organization-scope
`IAMManager` and so has the permissions, but renewing its own key destroys the credential mid-apply and
the follow-up create then has nothing to authenticate with. The module hardcodes the organization/project
ID inline rather than using variables.

The chicken-and-egg ordering (bootstrap IAM → create state bucket with local state → `tofu init -migrate-state`) and the DNS import commands are documented in [README.md](README.md). Don't re-derive them.

## Module conventions

Child modules under `tofu/modules/` declare `required_providers` in their own `providers.tf` **without version constraints**; versions are pinned only in [tofu/providers.tf](tofu/providers.tf). Those pins are **exact**, not ranges, so every provider bump arrives as a reviewable Renovate PR — a breaking change once slipped in through a `~> 2.0` range and was only caught at plan time. `tofu/bootstrap/` pins separately and has its own lock file, so the two root modules can diverge. No module takes an explicit `providers` block, so all of them inherit the root's default provider instances (including `organization_id`/`project_id`/`region`).

The `dns` module has no `main.tf`; its resources are split one file per domain
([shrimphouse_xyz.tf](tofu/modules/dns/shrimphouse_xyz.tf), [tomhesse_xyz.tf](tofu/modules/dns/tomhesse_xyz.tf)).
Records are deliberately one explicit resource each, never a `for_each` over a records map — a map key
rename would destroy and recreate live MX/SPF/DKIM records.

`modules/iam` is a generic factory — one Scaleway IAM application + policy + API key per instantiation. The root module instantiates it once with `for_each` over `local.iam_keys`, so instances are addressed as `module.iam["tem-immich"]`. Each instance's `expires_at` comes from `local.iam_key_expiry` looked up by the key's group, not from one shared date — see [Key expiry groups](#key-expiry-groups). Its API key sets `create_before_destroy`, because `expires_at` is `ForceNew` and a rotation would otherwise leave a moment with no valid key.

### Adding a per-service API key

One edit: add an entry to `local.iam_keys` in [tofu/main.tf](tofu/main.tf), keyed by application name
(`tem-<service>`, `acme-<service>` or `genai-<service>`), with `{ permissions = <permission set>, group = <expiry group> }`
as the value. Outputs are derived, so there is nothing to add in
[tofu/outputs.tf](tofu/outputs.tf). Commit as `feat(iam): add TEM API key for <service>`.

The map key becomes the `for_each` key, so **renaming a key destroys and recreates that application,
policy, and API key** — the new credentials then have to be redistributed. Treat the keys as stable.

This used to be three edits that all had to agree, which produced a real bug (commit `0b6cb43`,
"use correct module output for sabnzbd", where one service's outputs pointed at another's module).
That class of mistake is now impossible.

Permission sets in use: `DomainsDNSFullAccess` for ACME/DNS-01 keys, `TransactionalEmailEmailFullAccess` for mail-sending keys, `GenerativeApisModelAccess` for Generative APIs inference keys.

### Key expiry groups

`local.iam_key_expiry` maps three groups — `acme`, `apps`, `hosts` — to three separate dates, and
each entry in `local.iam_keys` names its group. `tem-loki`, `tem-mimir` and `tem-tyr` are machines;
`tem-seer`, despite the name, is an application.

The dates and their relative order are deliberate. **Do not consolidate them onto one date, reorder
them, or rotate the groups together** — each of those choices is load-bearing, and the reasoning is
kept outside this repo. Changing a date **is** a rotation: `expires_at` is `ForceNew`, so the key is
replaced and its credentials have to be redistributed. Never restructure these dates as a tidy-up.

Rotate one group at a time, and never earlier than a year before that group's own expiry —
Scaleway's rolling org-wide cap rejects anything further out. See
[README](README.md#the-organization-expiry-cap) for the earliest permissible date per group and
[README](README.md#per-service-key-rotation) for the procedure. To rotate one key ad hoc (suspected
leak) no config change is needed:

```sh
tofu apply -replace='module.iam["tem-immich"].scaleway_iam_api_key.this'
```

The `infra-opentofu` application itself holds `IAMApplicationManager` + `IAMPolicyManager` at
organization scope — deliberately **not** `IAMManager`, which additionally bundles every
`ProjectManager` permission and would let the key delete the project. Don't widen it back without a
reason; if an apply fails on IAM permissions, the missing capability is probably narrower than
`IAMManager`.

## TEM ↔ DNS wiring

The Transactional Email domain (`mail.shrimphouse.xyz`) is created with `autoconfig = false`, so its SPF/DKIM/DMARC/MX records are managed explicitly by the `dns` module instead of by Scaleway. The values flow `modules/tem` outputs → the `tem = { … }` object passed to the `dns` module in [tofu/main.tf](tofu/main.tf) → `var.tem.*` in [modules/dns/shrimphouse_xyz.tf](tofu/modules/dns/shrimphouse_xyz.tf). Adding a TEM-derived record means threading a new field through all three places.

The MX record uses `mx_config` (hostname) and `mx_priority` (number) as separate values. Before Scaleway provider 2.84, `mx_config` returned both joined by a space and had to be split; that form is gone.

Note the root zone already carries mailbox.org mail records (SPF, MX, four DKIM CNAMEs, DMARC); TEM records live under the `mail` subdomain and must not clash with them.

## Protected resources

The state bucket ([modules/storage](tofu/modules/storage/main.tf)) and the Storage Box ([modules/storagebox](tofu/modules/storagebox/main.tf)) both carry `prevent_destroy`, and the Storage Box also has `delete_protection = true` plus `ignore_changes = [ssh_keys]`. Destroying either requires deliberately removing those guards; don't do it as a side effect of another change.

## Secrets

Split by sensitivity:

- `tofu/terraform.tfvars` — gitignored, **non-secret only**: the organization/project IDs and
  `owner_contact_id`. (`organization_id` is already in cleartext in
  [bootstrap/main.tf](tofu/bootstrap/main.tf), and `project_id` is the same value, so neither is
  worth encrypting.)
- `tofu/secrets.sops.json` — **committed**, sops-encrypted: `storagebox_password` and the
  `storagebox_subaccounts` map (per-service passwords and home directories). The whole map lives
  here because OpenTofu cannot merge one variable across two var-files, so it travels as a unit even
  though `home_directory` is not secret.

Subaccounts are keyed by service name via `for_each`, so renaming a key destroys and recreates that
subaccount.

The single recipient is the OpenPGP key on the YubiKey; see [.sops.yaml](.sops.yaml). The decrypted
artifact is `tofu/secrets.auto.tfvars.json`, which OpenTofu auto-loads — JSON was chosen precisely so
it is a native var-file needing no conversion.

The normal path is the `with-secrets` wrapper in [flake.nix](flake.nix), which puts the cleartext in
tmpfs and **symlinks** it to that path rather than writing a file there. Both halves of that are
load-bearing: tmpfs because the repo is on copy-on-write btrfs where `shred` cannot erase, and the
symlink because it keeps the `.auto.tfvars.json` suffix that makes `-var-file` unnecessary. Don't
"simplify" it into a plain file in the repo. The wrapper runs its command without `exec`, because
`exec` would discard the `EXIT` trap and leak the cleartext. Neither variable has a default, so a
forgotten decrypt fails loudly instead of planning an empty subaccount map. Full procedure in
[README](README.md#secrets).

Two pre-commit hooks guard this: `forbid-secret-files` rejects `terraform.tfvars`, state files and a
decrypted `secrets.auto.tfvars.json` by name; `forbid-decrypted-sops` runs `sops filestatus` on any
`*.sops.*` file and rejects it if it is not actually encrypted. Its pattern requires a character
before `.sops.` so the cleartext `.sops.yaml` config is not itself flagged.

`var.storagebox_subaccounts` and the module's `var.subaccounts` are both marked `sensitive`. Because
OpenTofu rejects a sensitive `for_each`, [modules/storagebox/main.tf](tofu/modules/storagebox/main.tf)
iterates over `local.subaccount_config` — a projection of `nonsensitive(var.subaccounts)` that keeps
only `home_directory` and `access_settings`, so those stay readable in plan output — and looks the
password up as `var.subaccounts[each.key].password`, which stays sensitive. Don't collapse that local
back into `for_each = var.subaccounts`; it fails at plan time. The instance keys are unchanged by this
construction, so it causes no state churn.

The provider already marks `password` sensitive on both `hcloud_storage_box` and
`hcloud_storage_box_subaccount`, so plan output was redacted regardless. The variable-level marking is
the guardrail: it makes an unmarked `output` of those passwords a hard error rather than silent
exposure.

## Commits

Conventional Commits with a scope drawn from the area touched: `iam`, `dns`, `tem`, `bootstrap`, `hcloud`, `tofu`, `nix`, or none for `docs`/`chore`.
