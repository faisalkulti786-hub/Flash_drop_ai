#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
umask 077

razorpay_key_id="${RAZORPAY_TEST_KEY_ID:-}"
if [[ -z "$razorpay_key_id" ]]; then
  printf 'Enter your Razorpay TEST Key ID (starts with rzp_test_): '
  IFS= read -r razorpay_key_id
fi
razorpay_key_id="${razorpay_key_id//$'\e[200~'/}"
razorpay_key_id="${razorpay_key_id//$'\e[201~'/}"
razorpay_key_id="${razorpay_key_id//$'\r'/}"
razorpay_key_id="${razorpay_key_id#"${razorpay_key_id%%[![:space:]]*}"}"
razorpay_key_id="${razorpay_key_id%"${razorpay_key_id##*[![:space:]]}"}"
if [[ ! "$razorpay_key_id" =~ ^rzp_test_[A-Za-z0-9]+$ ]]; then
  printf 'Invalid RAZORPAY_TEST_KEY_ID format (expected rzp_test_...). No file was changed.\n' >&2
  exit 1
fi

printf 'Paste your Razorpay TEST Key Secret (it will not be displayed): '
IFS= read -r -s razorpay_secret
printf '\n'
razorpay_secret="${razorpay_secret//$'\e[200~'/}"
razorpay_secret="${razorpay_secret//$'\e[201~'/}"
razorpay_secret="${razorpay_secret//$'\r'/}"
razorpay_secret="${razorpay_secret#"${razorpay_secret%%[![:space:]]*}"}"
razorpay_secret="${razorpay_secret%"${razorpay_secret##*[![:space:]]}"}"
if [[ ! "$razorpay_secret" =~ ^[A-Za-z0-9]+$ ]]; then
  printf 'Invalid secret format. No file was changed.\n' >&2
  exit 1
fi

mkdir -p functions
config_tmp=$(mktemp functions/.razorpay-config.XXXXXX)
trap 'rm -f "$config_tmp"' EXIT
if [ -f functions/.env.local ]; then
  awk '!/^RAZORPAY_TEST_KEY_ID=/ && !/^RAZORPAY_TEST_KEY_SECRET=/{print}' functions/.env.local > "$config_tmp"
fi
printf 'RAZORPAY_TEST_KEY_ID=%s\nRAZORPAY_TEST_KEY_SECRET=%s\n' "$razorpay_key_id" "$razorpay_secret" >> "$config_tmp"
unset razorpay_key_id razorpay_secret
chmod 600 "$config_tmp"
mv "$config_tmp" functions/.env.local
chmod 600 functions/.env.local
printf 'Test credentials saved locally. Restart the Firebase emulators to load them.\n'
