#!/bin/bash

# ZFS UHES - ZFS User-Home-Encryption Script
# Author: Michael Janssen <m.janssen@lyrah.net>
# License: GPLv3 (See README.md for details)

# search for external config and load it
{ source ./adminscripts.cfg || source /etc/adminscripts.cfg || source /usr/local/etc/adminscripts.cfg ; } 2>/dev/null || echo "Warning: No config file found!"

# load version.nfo
{ source ./version.nfo || source /opt/adminscripts/version.nfo ; } 2>/dev/null || echo "Warning: Version file not found!"

set -euo pipefail

ZFS_POOL="${ZFS_POOL:-tank}"
HOME_DATASET="${ZFS_POOL}/home"
HOME_BASE="/${ZFS_POOL}/home"
DEFAULT_SHELL="${DEFAULT_SHELL:-/bin/bash}"
MIN_PASSPHRASE_LEN="${MIN_PASSPHRASE_LEN:-8}"

KEYFILE=""
CREATED_DATASET=""
CREATED_USER=""

cleanup() {
    if [[ -n "${KEYFILE}" && -e "${KEYFILE}" ]]; then
        shred -u "${KEYFILE}" 2>/dev/null || rm -f "${KEYFILE}"
    fi
}

rollback_on_error() {
    local exit_code=$?
    cleanup
    if [[ "${exit_code}" -ne 0 ]]; then
        echo "Error occurred (exit ${exit_code}). Rolling back..." >&2
        if [[ -n "${CREATED_USER}" ]] && getent passwd "${CREATED_USER}" >/dev/null 2>&1; then
            userdel "${CREATED_USER}" 2>/dev/null || true
        fi
        if [[ -n "${CREATED_DATASET}" ]] && zfs list "${CREATED_DATASET}" >/dev/null 2>&1; then
            zfs destroy -r "${CREATED_DATASET}" 2>/dev/null || true
        fi
    fi
}
trap rollback_on_error EXIT

echo "▒███████▒  █████▒ ██████     █    ██  ██░ ██ ▓█████   ██████ "
echo "▒ ▒ ▒ ▄▀░▓██   ▒▒██    ▒     ██  ▓██▒▓██░ ██▒▓█   ▀ ▒██    ▒ "
echo "░ ▒ ▄▀▒░ ▒████ ░░ ▓██▄      ▓██  ▒██░▒██▀▀██░▒███   ░ ▓██▄   "
echo "  ▄▀▒   ░░▓█▒  ░  ▒   ██▒   ▓▓█  ░██░░▓█ ░██ ▒▓█  ▄   ▒   ██▒"
echo "▒███████▒░▒█░   ▒██████▒▒   ▒▒█████▓ ░▓█▒░██▓░▒████▒▒██████▒▒"
echo "░▒▒ ▓░▒░▒ ▒ ░   ▒ ▒▓▒ ▒ ░   ░▒▓▒ ▒ ▒  ▒ ░░▒░▒░░ ▒░ ░▒ ▒▓▒ ▒ ░"
echo "░░▒ ▒ ░ ▒ ░     ░ ░▒  ░ ░   ░░▒░ ░ ░  ▒ ░▒░ ░ ░ ░  ░░ ░▒  ░ ░"
echo "░ ░ ░ ░ ░ ░ ░   ░  ░  ░      ░░░ ░ ░  ░  ░░ ░   ░   ░  ░  ░  "
echo "  ░ ░                 ░        ░      ░  ░  ░   ░  ░      ░  "
echo "                                         Version : "${VERSION:-unknown}""
echo "+-+-+-+ +-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+ +-+-+-+-+-+-+"
echo "|Z|F|S| |U|s|e|r|-|H|o|m|e|-|E|n|c|r|y|p|t|i|o|n| |S|c|r|i|p|t|"
echo "+-+-+-+ +-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+ +-+-+-+-+-+-+"
sleep 2

# --- Root check ---
if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: This script must be run as root." >&2
    exit 1
fi

# --- Prompt for and validate username ---
read -rp "New username: " USERNAME

if [[ -z "${USERNAME}" ]]; then
    echo "Error: Username cannot be empty." >&2
    exit 1
fi

if ! [[ "${USERNAME}" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
    echo "Error: Invalid username (only lowercase letters, digits, '_' and '-' are allowed)." >&2
    exit 1
fi

# --- Check if user or dataset already exists ---
if getent passwd "${USERNAME}" >/dev/null 2>&1; then
    echo "Error: User '${USERNAME}' already exists." >&2
    exit 1
fi

USER_DATASET="${HOME_DATASET}/${USERNAME}"
USER_HOME="${HOME_BASE}/${USERNAME}"

if zfs list "${USER_DATASET}" >/dev/null 2>&1; then
    echo "Error: ZFS dataset '${USER_DATASET}' already exists." >&2
    exit 1
fi

# --- Prompt for password once (with confirmation and length check) ---
read -rs -p "Password for '${USERNAME}' (min ${MIN_PASSPHRASE_LEN} chars, used for ZFS and login): " PASSWORD
echo
read -rs -p "Confirm password: " PASSWORD_CONFIRM
echo

if [[ -z "${PASSWORD}" ]]; then
    echo "Error: Password cannot be empty." >&2
    exit 1
fi

if [[ "${#PASSWORD}" -lt "${MIN_PASSPHRASE_LEN}" ]]; then
    echo "Error: Password must be at least ${MIN_PASSPHRASE_LEN} characters long for ZFS encryption." >&2
    exit 1
fi

if [[ "${PASSWORD}" != "${PASSWORD_CONFIRM}" ]]; then
    echo "Error: Passwords do not match." >&2
    exit 1
fi
unset PASSWORD_CONFIRM

# --- Ensure parent dataset exists ---
if ! zfs list "${HOME_DATASET}" >/dev/null 2>&1; then
    echo "Creating parent dataset '${HOME_DATASET}'..."
    zfs create -o mountpoint="${HOME_BASE}" "${HOME_DATASET}"
fi

# --- Write temporary keyfile for ZFS creation ---
KEYFILE="$(mktemp /run/zfs-key.XXXXXX)"
chmod 600 "${KEYFILE}"
printf '%s' "${PASSWORD}" > "${KEYFILE}"

# --- Create encrypted ZFS home dataset ---
echo "Creating encrypted ZFS dataset '${USER_DATASET}'..."
zfs create \
    -o encryption=aes-256-gcm \
    -o keyformat=passphrase \
    -o keylocation="file://${KEYFILE}" \
    -o mountpoint="${USER_HOME}" \
    "${USER_DATASET}"
CREATED_DATASET="${USER_DATASET}"

# Switch keylocation to prompt so ZFS does not expect the temporary keyfile later
zfs set keylocation=prompt "${USER_DATASET}"

# Remove temporary keyfile right away
shred -u "${KEYFILE}" 2>/dev/null || rm -f "${KEYFILE}"
KEYFILE=""

# --- Create system user (-M because the ZFS home dataset already exists) ---
echo "Creating system user '${USERNAME}'..."
useradd -M -d "${USER_HOME}" -s "${DEFAULT_SHELL}" "${USERNAME}"
CREATED_USER="${USERNAME}"

# --- Populate home directory from /etc/skel and set permissions ---
cp -a /etc/skel/. "${USER_HOME}/"
chown -R "${USERNAME}:${USERNAME}" "${USER_HOME}"
chmod 700 "${USER_HOME}"

# --- Set system login password ---
echo "Setting login password for '${USERNAME}'..."
printf '%s:%s\n' "${USERNAME}" "${PASSWORD}" | chpasswd
unset PASSWORD

# Clear rollback markers on full success
CREATED_DATASET=""
CREATED_USER=""

echo "Done: User '${USERNAME}' and encrypted home '${USER_HOME}' (${USER_DATASET}) have been created."
