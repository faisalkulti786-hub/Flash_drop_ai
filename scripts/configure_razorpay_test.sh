#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
umask 077
printf 'Paste your Razorpay TEST Key Secret (it will not be displayed): '
IFS= read -r -s razorpay_secret
printf '\n'
if [[ ! "$razorpay_secret" =~ ^[A-Za-z0-9]+$ ]]; then
  printf 'Invalid secret format. No file was changed.\n' >&2
  exit 1
fi
printf 'RAZORPAY_TEST_KEY_ID=rzp_test_U86hfpm4LDxASo\nRAZORPAY_TEST_KEY_SECRET=%s\n' "$razorpay_secret" > functions/.env.local
unset razorpay_secret
printf 'Test credentials saved locally. Restart the Firebase emulators to load them.\n'
