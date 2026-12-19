#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
umask 077
printf 'Paste your Gemini API key (it will not be displayed): '
IFS= read -r -s gemini_key
printf '\n'
# Some terminals wrap pasted text in bracketed-paste control sequences.
gemini_key="${gemini_key//$'\e[200~'/}"
gemini_key="${gemini_key//$'\e[201~'/}"
gemini_key="${gemini_key//$'\r'/}"
gemini_key="${gemini_key#"${gemini_key%%[![:space:]]*}"}"
gemini_key="${gemini_key%"${gemini_key##*[![:space:]]}"}"
gemini_key="${gemini_key#GEMINI_API_KEY=}"
gemini_key="${gemini_key#\"}"
gemini_key="${gemini_key%\"}"
gemini_key="${gemini_key#\'}"
gemini_key="${gemini_key%\'}"
# Accept a standard Google API key embedded in copied labels or shell syntax.
if [[ "$gemini_key" =~ (AIza[[:alnum:]_-]{35}) ]]; then
  gemini_key="${BASH_REMATCH[1]}"
fi
if [[ -z "$gemini_key" ]]; then
  printf 'Nothing was entered. Copy the API key before starting this command, then paste it at the prompt. No file was changed.\n' >&2
  exit 1
fi
if [[ "$gemini_key" == cd\ * || "$gemini_key" == *configure_gemini_test.sh* ]]; then
  printf 'A Terminal command was pasted, not the API key. Leave this prompt open, then copy the key from Google AI Studio and paste it here. No file was changed.\n' >&2
  exit 1
fi
if [[ ! "$gemini_key" =~ ^[A-Za-z0-9_.-]+$ ]]; then
  printf 'Entry contains unsupported characters (received %s characters). Copy only the API key, not a URL or command. No file was changed.\n' "${#gemini_key}" >&2
  exit 1
fi
mkdir -p functions
config_tmp=$(mktemp functions/.gemini-config.XXXXXX)
trap 'rm -f "$config_tmp"' EXIT
if [ -f functions/.env.local ]; then
  awk '!/^GEMINI_API_KEY=/{print}' functions/.env.local > "$config_tmp"
fi
printf 'GEMINI_API_KEY=%s\n' "$gemini_key" >> "$config_tmp"
unset gemini_key
chmod 600 "$config_tmp"
mv "$config_tmp" functions/.env.local
chmod 600 functions/.env.local
printf 'Gemini key saved locally. Restart the Firebase emulators to load it.\n'
