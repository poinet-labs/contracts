#!/usr/bin/env bash
# Run on the Linux deployment host. The keystore password is bound to this host.
set -euo pipefail
umask 077

wallet_root=/var/lib/poinet/wallets
wallet_dir=$wallet_root/deployer-worker
credential=deployer-worker.pass
cast_bin=${CAST_BIN:-/opt/poinet/bin/cast}

[[ $EUID == 0 ]] || { echo 'Run as root on the deployment host.' >&2; exit 1; }
install -d -m 0700 "$wallet_root"
exec 9<"$wallet_root"
flock -x 9

# Verify the recovered key before publishing the address or accepting an existing wallet.
address() (
  # Cast requires a regular file. Keep it root-only on the volatile /run filesystem.
  passfile=$(mktemp /run/poinet-wallet-pass.XXXXXXXX)
  trap 'rm -f -- "$passfile"' EXIT
  systemd-creds decrypt --name="$credential" "$1/password.cred" - >"$passfile"
  "$cast_bin" wallet address --keystore "$1/keystore.json" --password-file "$passfile"
)

if [[ -d "$wallet_dir" ]]; then
  address "$wallet_dir"
  exit 0
fi

stage=$(mktemp -d "$wallet_root/.create.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
openssl rand -hex 32 | systemd-creds encrypt --with-key=host --name="$credential" - "$stage/password.cred"
CAST_PASSWORD=$(systemd-creds decrypt --name="$credential" "$stage/password.cred" -) \
  "$cast_bin" wallet new "$stage" keystore.json >/dev/null
public_address=$(address "$stage")
mv -T "$stage" "$wallet_dir"
printf '%s\n' "$public_address"
