{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    git-hooks-nix = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, git-hooks-nix, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      pre-commit = git-hooks-nix.lib.${system}.run {
        src = ./.;

        hooks = {
          # Commits
          convco.enable = true;

          # Misc
          check-added-large-files.enable = true;
          check-case-conflicts.enable = true;
          check-merge-conflicts.enable = true;

          # Nix
          deadnix.enable = true;
          nixfmt.enable = true;
          statix.enable = true;

          # Secrets
          detect-private-keys.enable = true;
          ripsecrets = {
            enable = true;
            excludes = [ "\\.pub$" ];
          };

          # Refuse the files .gitignore is only advisory about. Their contents
          # are passwords and state, which no pattern-based scanner will catch.
          forbid-secret-files = {
            enable = true;
            name = "forbid committing tfvars or tfstate";
            entry = toString (
              pkgs.writeShellScript "forbid-secret-files" ''
                echo "refusing to commit secret-bearing files:" >&2
                printf '  %s\n' "$@" >&2
                exit 1
              ''
            );
            files = "(^|/)(terraform\\.tfvars|secrets\\.auto\\.tfvars\\.json)$|\\.tfstate(\\.backup)?$";
          };

          # The sops footgun the denylist above cannot catch: decrypting a file
          # in place to edit it, then committing before re-encrypting. These
          # files are meant to be committed -- just never in cleartext. The
          # pattern needs a character before ".sops." so it skips the
          # .sops.yaml config itself, which is cleartext by design.
          # `sops filestatus` exits 0 either way, so the answer is its JSON.
          forbid-decrypted-sops = {
            enable = true;
            name = "forbid committing decrypted sops files";
            entry = toString (
              pkgs.writeShellScript "forbid-decrypted-sops" ''
                status=0
                for file in "$@"; do
                  if [ "$(${pkgs.sops}/bin/sops filestatus "$file" \
                    | ${pkgs.jq}/bin/jq -r '.encrypted')" != "true" ]; then
                    echo "refusing to commit a decrypted sops file: $file" >&2
                    status=1
                  fi
                done
                if [ "$status" -ne 0 ]; then
                  echo "re-encrypt it with: sops encrypt --in-place <file>" >&2
                fi
                exit "$status"
              ''
            );
            files = "[^/]\\.sops\\.(ya?ml|json|env)$";
          };

          # OpenTofu, not Terraform, so this is not the built-in hook.
          tofu-fmt = {
            enable = true;
            name = "tofu fmt";
            entry = "${pkgs.opentofu}/bin/tofu fmt -recursive tofu";
            files = "\\.tf$";
            pass_filenames = false;
          };
        };
      };

      # Materialise the Storage Box secrets for the duration of one command.
      # The cleartext goes to tmpfs and is symlinked into tofu/ under the
      # auto-loaded name, so no OpenTofu command needs -var-file; both are
      # removed when the wrapped command exits, however it exits.
      with-secrets = pkgs.writeShellApplication {
        name = "with-secrets";

        runtimeInputs = [
          pkgs.coreutils
          pkgs.git
          pkgs.sops
          pkgs.util-linux
        ];

        text = ''
          umask 077

          if [ "$#" -eq 0 ]; then
            echo "usage: with-secrets <command> [args...]" >&2
            exit 64
          fi

          root="$(git rev-parse --show-toplevel)"
          encrypted="$root/tofu/secrets.sops.json"
          link="$root/tofu/secrets.auto.tfvars.json"

          # tmpfs or nothing. Falling back to the repo would put cleartext on
          # btrfs, where shred cannot reliably erase it and a snapshot would
          # keep it -- exactly what this wrapper exists to avoid.
          if [ -n "''${XDG_RUNTIME_DIR:-}" ] && [ -d "''${XDG_RUNTIME_DIR:-}" ]; then
            runtime="$XDG_RUNTIME_DIR"
          elif [ -d /dev/shm ]; then
            runtime=/dev/shm
          else
            echo "with-secrets: no tmpfs (XDG_RUNTIME_DIR unset, /dev/shm missing)" >&2
            exit 1
          fi

          # A regular file here is the manual decrypt artifact. Don't clobber
          # it, but don't run either: it holds the same secrets in cleartext
          # and would mask the one we are about to create.
          if [ -e "$link" ] && [ ! -L "$link" ]; then
            echo "with-secrets: $link already exists as a regular file" >&2
            echo "remove it first -- it holds the same secrets in cleartext" >&2
            exit 1
          fi

          # Fail fast rather than block: a second run waiting silently behind a
          # long apply is more confusing than being told to wait.
          exec 9>"$runtime/with-secrets.lock"
          if ! flock -n 9; then
            echo "with-secrets: another run holds the secrets; wait for it to finish" >&2
            exit 1
          fi

          plaintext="$(mktemp --suffix=.json "$runtime/with-secrets.XXXXXXXX")"

          cleanup() {
            rm -f "$link" "$plaintext"
          }
          trap cleanup EXIT INT TERM

          sops decrypt "$encrypted" > "$plaintext"

          # -f because a dangling symlink may survive a killed run.
          ln -sfn "$plaintext" "$link"

          # Deliberately not `exec`: that would replace this shell and discard
          # the trap above, leaving the cleartext behind.
          "$@"
        '';
      };
    in
    {
      checks.${system}.pre-commit = pre-commit;

      devShells.${system}.default = pkgs.mkShell {
        packages = [
          pkgs.opentofu
          pkgs.sops
          with-secrets
        ]
        ++ pre-commit.enabledPackages;

        shellHook = pre-commit.shellHook + ''
          if [ -z "''${SCW_ACCESS_KEY:-}" ]; then
            read -rp "Scaleway Access Key: " SCW_ACCESS_KEY
          fi
          if [ -z "''${SCW_SECRET_KEY:-}" ]; then
            read -rsp "Scaleway Secret Key: " SCW_SECRET_KEY
            echo
          fi
          if [ -z "''${HCLOUD_TOKEN:-}" ]; then
            read -rsp "Hetzner Cloud API Token: " HCLOUD_TOKEN
            echo
          fi

          export SCW_ACCESS_KEY
          export SCW_SECRET_KEY
          export AWS_ACCESS_KEY_ID="$SCW_ACCESS_KEY"
          export AWS_SECRET_ACCESS_KEY="$SCW_SECRET_KEY"
          export HCLOUD_TOKEN

          # Without this, running OpenTofu outside `with-secrets` sits at an
          # "Enter a value:" prompt for the two secret variables instead of
          # failing, since neither has a default. It does not affect the apply
          # confirmation, but it does disable the `tofu init` state-migration
          # prompt -- that one-off needs TF_INPUT=1 (the -input=true flag does
          # not override this variable).
          export TF_INPUT=0
        '';
      };
    };
}
