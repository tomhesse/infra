# infra

Homelab infrastructure as code, managed with [OpenTofu](https://opentofu.org/).

## Repo layout

```
flake.nix                   # Nix dev shell (OpenTofu, sops, with-secrets, credentials)
flake.lock                  # Pinned Nix dependencies
.sops.yaml                  # sops recipients and which files they apply to
tofu/
  backend.tf                # S3 backend configuration (Scaleway Object Storage)
  providers.tf              # Provider configuration and version pins (Scaleway, Hetzner Cloud)
  main.tf                   # Root module: instantiates the modules below, declares the Hetzner SSH key
  variables.tf              # Root-level input variables
  outputs.tf                # Per-service API key credentials (all sensitive)
  terraform.tfvars          # Non-secret variable values (gitignored, contains personal data)
  terraform.tfvars.example  # Template for the above (committed)
  secrets.sops.json         # Storage Box passwords, sops-encrypted (committed)
  .terraform.lock.hcl       # Provider dependency lock file (committed)
  keys/
    thesse.pub              # SSH public key, uploaded to Hetzner Cloud
  modules/
    dns/                    # Domain registrations + DNS records (incl. TEM-derived mail records)
    storage/                # Object storage bucket holding this repo's remote state
    tem/                    # Transactional Email domain (mail.shrimphouse.xyz)
    iam/                    # Generic factory: one IAM application + policy + API key
    storagebox/             # Hetzner Storage Box and its per-service subaccounts
  bootstrap/
    main.tf                 # IAM application, policy, and API key
    outputs.tf              # API key credentials (sensitive)
```

## Prerequisites

- [Nix](https://nixos.org/) with flakes enabled
- A Scaleway account with API keys
- A Hetzner Cloud account with an API token
- The YubiKey holding the OpenPGP key that `tofu/secrets.sops.json` is encrypted to, plus a working
  `gpg-agent` with `pcscd` running to reach it

## Getting started

Enter the dev shell to get all required tools (OpenTofu, etc.) and set up credentials:

```sh
nix develop
```

This will prompt for your Scaleway Access Key and Secret Key and your Hetzner Cloud API token.
The Scaleway keys are exported as `SCW_ACCESS_KEY` / `SCW_SECRET_KEY` and mirrored into
`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, since the S3 backend authenticates with the same
credentials. The Hetzner token is exported as `HCLOUD_TOKEN` for the Hetzner Cloud provider.

The two secrets are read without echo. Variables that are already set are left alone, so you can
export them beforehand to skip the prompts or to use the shell non-interactively.

The shell also exports `TF_INPUT=0`, so a missing variable is an immediate error rather than an
"Enter a value:" prompt. The one command that wants a prompt is `tofu init` when it has state to
migrate — see [Initialize the root module](#2-initialize-the-root-module).

Entering the shell also installs the pre-commit hooks, which format OpenTofu files, lint Nix, scan
for secrets, refuse to commit `terraform.tfvars`, a state file or a decrypted
`secrets.auto.tfvars.json`, and reject a `*.sops.*` file that is not actually encrypted.

The root module also needs variable values. Copy the template and fill it in:

```sh
cp tofu/terraform.tfvars.example tofu/terraform.tfvars
```

`terraform.tfvars` is gitignored and holds non-secret values only: `organization_id`, `project_id`
and `owner_contact_id` are required, `region` has a default.

The Storage Box passwords are secrets and live encrypted in `tofu/secrets.sops.json`. Run OpenTofu
through the `with-secrets` wrapper so they are decrypted only for the duration of the command — see
[Secrets](#secrets).

## Secrets

`tofu/secrets.sops.json` holds the Hetzner Storage Box root password and the
`storagebox_subaccounts` map (per-service passwords and home directories), encrypted with
[sops](https://github.com/getsops/sops). It is committed. Everything else in `terraform.tfvars` is
non-secret and stays in cleartext.

The only recipient is the OpenPGP key on the YubiKey (fingerprint in [.sops.yaml](.sops.yaml)), so
every command below needs the key inserted and the user PIN.

Run OpenTofu through `with-secrets`, a wrapper the dev shell provides:

```sh
with-secrets tofu plan
with-secrets tofu apply
with-secrets fish        # a session, to run several commands on one decrypt
```

It decrypts into tmpfs (`$XDG_RUNTIME_DIR`, falling back to `/dev/shm`) at mode 600, symlinks that
into `tofu/` as `secrets.auto.tfvars.json`, runs your command, and removes both however the command
exits — including on Ctrl-C. The cleartext never touches the repo's filesystem, so there is nothing
to clean up afterwards and nothing for a snapshot to retain.

Because the symlink carries the `.auto.tfvars.json` suffix, OpenTofu loads it automatically
alongside `terraform.tfvars` — no `-var-file` flag anywhere.

Two refusals are deliberate. A second concurrent `with-secrets` fails fast rather than waiting
behind a long apply, and the wrapper will not run while a *regular* file sits at
`tofu/secrets.auto.tfvars.json` — that is the manual artifact below, and it would mask the real one.

Neither `storagebox_password` nor `storagebox_subaccounts` has a default, so running OpenTofu
without the wrapper fails with "No value for required variable" rather than planning an empty
subaccount map. That is an immediate failure only because the dev shell sets `TF_INPUT=0`; without
it OpenTofu would wait at an "Enter a value:" prompt instead.

### Without the wrapper

If you want a long-lived decrypted file — to run many commands, or to inspect it — decrypt by hand
and remove it when done:

```sh
(umask 077 && sops decrypt tofu/secrets.sops.json > tofu/secrets.auto.tfvars.json)
shred -u tofu/secrets.auto.tfvars.json
```

The `umask` is not optional: shell redirection otherwise creates the file with your default
permissions, which on most setups is world-readable. The file is gitignored and the pre-commit hooks
refuse it by name.

Note that `shred` cannot guarantee erasure here. This repo lives on btrfs, which is
copy-on-write — overwriting a file need not touch the blocks that held the old contents, and a
snapshot keeps them regardless. `shred` still unlinks the file, but treat the contents as having
existed on disk. That is the reason `with-secrets` uses tmpfs.

To change a password, edit the encrypted file in place — sops decrypts to a temporary file, opens
`$EDITOR`, and re-encrypts on save:

```sh
sops edit tofu/secrets.sops.json
```

Values are encrypted individually and the JSON keys stay in cleartext, so a password change is a
one-line diff. Do not reformat the file; that rewrites every ciphertext.

### Adding a recipient

There is no second recipient and no age fallback: losing the YubiKey means the encrypted file is
recoverable only from the offline backup of the primary key. To add a backup key, append its
fingerprint to the `pgp` list in [.sops.yaml](.sops.yaml), then re-encrypt the existing file to the
new recipient set:

```sh
sops updatekeys tofu/secrets.sops.json
```

`updatekeys` rewrites the recipients without changing the plaintext. Editing `.sops.yaml` alone has
no effect on files that already exist.

## State

The root module stores state remotely in the `infra-tofu-state` S3 bucket on Scaleway (`nl-ams`). Running `tofu init` will configure the backend automatically.

The bootstrap module uses local state, which is not committed to the repo.

## Bootstrapping

Bootstrapping requires a **personal Scaleway API key** with organization-level permissions (IAM access), because nothing else exists yet. Run these steps once to set up the infrastructure that the root module depends on.

### 1. Bootstrap IAM (`tofu/bootstrap/`)

The bootstrap module creates the IAM application and API key used by the root module.

```sh
cd tofu/bootstrap
tofu init
tofu apply
```

After applying, retrieve the credentials:

```sh
tofu output -raw access_key
tofu output -raw secret_key
```

Use these as `SCW_ACCESS_KEY` / `SCW_SECRET_KEY` and `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` for the root module.

### 2. Initialize the root module

On first apply, the S3 state bucket does not exist yet. Temporarily comment out the `backend "s3"` block in `backend.tf` to use local state:

```sh
cd tofu
tofu init
tofu apply
```

Then uncomment the backend block and migrate the state to the new bucket:

```sh
TF_INPUT=1 tofu init -migrate-state
```

`TF_INPUT=1` is needed because the dev shell exports `TF_INPUT=0`, and this is the one command that
has to ask a question — whether to copy the existing state. Note that `-input=true` does **not**
override the environment variable; only setting `TF_INPUT=1` does.

### 3. Import existing DNS resources

The domain registrations and NS records already exist at Scaleway and must be imported into state:

```sh
cd tofu
tofu import module.dns.scaleway_domain_registration.shrimphouse_xyz shrimphouse.xyz
tofu import module.dns.scaleway_domain_registration.tomhesse_xyz tomhesse.xyz
tofu import module.dns.scaleway_domain_record.shrimphouse_xyz_ns_root_0 shrimphouse.xyz/<record-id>
tofu import module.dns.scaleway_domain_record.shrimphouse_xyz_ns_root_1 shrimphouse.xyz/<record-id>
tofu import module.dns.scaleway_domain_record.tomhesse_xyz_ns_root_0 tomhesse.xyz/<record-id>
tofu import module.dns.scaleway_domain_record.tomhesse_xyz_ns_root_1 tomhesse.xyz/<record-id>
```

Scaleway owns the apex NS record set of every zone it hosts and recreates it on delete, so these
records are always imported, never created by OpenTofu. They are the zone's own NS set, not the
registry delegation — changing who answers for a domain happens at the registrar.

To find the NS record IDs:

```sh
curl -s -H "X-Auth-Token: $SCW_SECRET_KEY" \
  "https://api.scaleway.com/domain/v2beta1/dns-zones/<domain>/records?type=NS"
```

The domain registration is imported by domain name. This requires Scaleway provider 2.84 or later;
before that only `<project-id>/<task-id>` worked, and registration tasks are archived after a while,
which can make that form unusable. On older providers the error message reads
`expected 'projectID/domainName'` but the ID is in fact parsed as a task ID — the message is wrong.

The registration resource needs `owner_contact_id` in `terraform.tfvars` — the ID of the existing
Scaleway contact that owns the domain, readable from `tofu state show` after the import. Since
OpenTofu evaluates variables before importing, pass it inline on the import command the first time:

```sh
tofu import -var 'owner_contact_id=<id>' \
  module.dns.scaleway_domain_registration.shrimphouse_xyz shrimphouse.xyz
```

The contact is referenced by ID rather than declared inline because the registrar API does not
return contact fields on read, and changing a registrant requires a domain trade — the provider
refuses the change and directs you to the Scaleway console.

### Key renewal

This covers the `infra-opentofu` bootstrap key only. For the per-service keys, see
[Per-service key rotation](#per-service-key-rotation).

The API key has an expiration date set in `bootstrap/main.tf`. To renew, update the `expires_at` field and apply:

```sh
cd tofu/bootstrap
tofu apply
```

This will destroy the old key and create a new one. **Use a personal API key for this, not the
`infra-opentofu` key itself.** The application does have the permissions (organization-scope
`IAMManager`), but the replacement destroys before it creates, so renewing the key you are
authenticating with leaves the create step with no valid credentials.

Retrieve the new credentials and update all environments using the old key:

```sh
tofu output -raw access_key
tofu output -raw secret_key
```

## Usage

Needs `tofu/terraform.tfvars` (see [Getting started](#getting-started)), and the commands below must
be run through `with-secrets` so the Storage Box passwords are available (see [Secrets](#secrets)).

```sh
cd tofu
tofu init
tofu plan
tofu apply
```

## Per-service key rotation

The per-service IAM API keys expire in three groups — `acme`, `apps`, `hosts` — each with its own
date in `local.iam_key_expiry` in [tofu/main.tf](tofu/main.tf). Rotate one group at a time.

### The organization expiry cap

Scaleway caps how far in the future `expires_at` may be set, org-wide. Exceeding it fails at apply
time:

```
expires_at does not respect constraint, expiration date ... is too far in the future,
organization security settings limit API key expiration to ...
```

The cap is rolling — creation time plus the configured maximum, currently one year — so a target
date more than a year out is rejected until the rotation itself is close enough. Each group's date
in `local.iam_key_expiry` is therefore **bumped at that group's rotation, not in advance**; a group
still waiting its turn keeps its current date, so a plan between rotations stays empty.

Current schedule:

| Group   | Rotate on/after | Set expiry to |
| ------- | --------------- | ------------- |
| `acme`  | `2026-11-15`    | `2027-11-15`  |
| `apps`  | `2026-12-27`    | `2027-12-27`  |
| `hosts` | `2027-02-07`    | `2028-02-07`  |

Rotating a group *earlier* than its date is what fails — the key would have to live longer than the
cap allows. Later is always safe; the cap moves forward with creation time. The cap itself lives at
Console → Organization → Security settings → Credential limitations → Set up API keys duration;
changing it does not affect existing keys.

`create_before_destroy` means a rejected date fails before anything is destroyed, so a botched date
leaves the old keys intact and working.

### Rotating a group

Bump that group's date and apply:

```sh
cd tofu
tofu plan      # expect only scaleway_iam_api_key replacements, no application/policy changes
tofu apply
```

An application or policy showing up in the plan means a `local.iam_keys` map key changed — that
destroys and recreates the identity, not just the credential. Fix the key spelling before applying.

Then redistribute the new credentials:

```sh
tofu output -json iam_access_keys | jq -r 'to_entries[] | "\(.key)\t\(.value)"'
tofu output -json iam_secret_keys | jq -r 'to_entries[] | "\(.key)\t\(.value)"'
```

For `tem-*` keys the secret key is the SMTP password; `tem_smtp_host`, `tem_smtps_port` and
`tem_smtps_auth_user` are unchanged. For `acme-*` keys both the access and secret key are needed for
DNS-01.

`create_before_destroy` on the key resource prevents a gap in key *existence*, but not a gap in the
validity of already-deployed config: the old secret stops working the moment the apply finishes, so
redistribute in the same sitting. To narrow that window, target one group:

```sh
tofu apply -target='module.iam["tem-loki"]' \
           -target='module.iam["tem-mimir"]' \
           -target='module.iam["tem-tyr"]'
```

Afterwards, confirm delivery actually works — send a test mail from a rotated host — and finish with
an untargeted `tofu apply`, which should be a no-op.
