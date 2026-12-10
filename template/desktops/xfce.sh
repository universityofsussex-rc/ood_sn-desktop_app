#!/usr/bin/env bash
# SN desktop (xfce) launcher for OOD bc_desktop

# --- Per-job runtime dir -------------------------------------------------
export XDG_RUNTIME_DIR="$(mktemp -d -p /tmp "xdg_runtime.${USER}.${SLURM_JOB_ID}.XXXXXX")"
chmod 700 "$XDG_RUNTIME_DIR"
export ICEAUTHORITY="${XDG_RUNTIME_DIR}/ICEauthority"

cleanup() {
  [[ -n "${DBUS_SESSION_BUS_PID:-}" ]] && kill "$DBUS_SESSION_BUS_PID" 2>/dev/null
  rm -rf "$XDG_RUNTIME_DIR"
}
trap cleanup EXIT

# --- XDG layout ----------------------------------------------------------
export XDG_CONFIG_HOME="${HOME}/.sn_desktop_config"
export XDG_DATA_HOME="${HOME}/.sn_desktop_data"
export XDG_CACHE_HOME="${HOME}/.sn_desktop_cache"
export XDG_DESKTOP_DIR="${HOME}/SN_Desktop"
export XDG_TEMPLATES_DIR="$HOME/SN_Templates"
export XDG_PUBLICSHARE_DIR="$HOME/SN_Public"
export XDG_DOCUMENTS_DIR="$HOME/SN_Documents"
export XDG_MUSIC_DIR="$HOME/SN_Music"
export XDG_PICTURES_DIR="$HOME/SN_Pictures"
export XDG_VIDEOS_DIR="$HOME/SN_Videos"

SKEL=/mnt/shared/public/sn-desktop

# Seed from skeleton only on first use, and only rewrite placeholders in what
# we just copied. (Previously sed -i ran over every file in config/data/desktop
# on every launch, rewriting them all over NFS.)
seed() {  # seed <src> <dest>
  local src="$1" dest="$2"
  if [[ ! -d "$dest" ]]; then
    rsync -a "$src/" "$dest/"
    grep -rlZ '__USER__' "$dest" 2>/dev/null | xargs -0 -r sed -i "s|__USER__|${USER}|g"
  fi
}
seed "$SKEL/.config"  "$XDG_CONFIG_HOME"
seed "$SKEL/data"     "$XDG_DATA_HOME"
seed "$SKEL/Desktop"  "$XDG_DESKTOP_DIR"

mkdir -p "$XDG_CACHE_HOME" "$XDG_TEMPLATES_DIR" "$XDG_PUBLICSHARE_DIR" \
         "$XDG_DOCUMENTS_DIR" "$XDG_MUSIC_DIR" "$XDG_PICTURES_DIR" "$XDG_VIDEOS_DIR"

CONFIG="${XDG_CONFIG_HOME}"

# --- Lmod (for module use inside the desktop/terminals) ------------------
# NB: this does NOT fix "module: command not found" at slurm_script line 3 —
# that runs before this file; source Lmod there too (before.sh / script wrapper).
if [ -f /etc/profile.d/lmod.sh ]; then
  source /etc/profile.d/lmod.sh
elif [ -f /usr/share/lmod/lmod/init/profile ]; then
  source /usr/share/lmod/lmod/init/profile
fi

# Remove any preconfigured monitors
if [[ -f "${CONFIG}/monitors.xml" ]]; then
  mv "${CONFIG}/monitors.xml" "${CONFIG}/monitors.xml.bak"
fi

# Copy over default panel if doesn't exist, otherwise it will prompt the user
PANEL_CONFIG="${CONFIG}/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
if [[ ! -e "${PANEL_CONFIG}" ]]; then
  mkdir -p "$(dirname "${PANEL_CONFIG}")"
  cp "/etc/xdg/xfce4/panel/default.xml" "${PANEL_CONFIG}"
fi

# Don't restore saved sessions: home is shared across nodes/clusters, and a
# stale saved session (from a killed job, or staging) can bring up a broken desktop.
rm -rf "${XDG_CACHE_HOME}/sessions"

# --- Start dbus BEFORE xfconf-query --------------------------------------
# (xfconf-query talks to xfconfd over dbus; without a bus it autolaunches one
# per call, which is slow and leaves stray daemons.)
# eval because it can conflict with a conda environment:
# see https://github.com/OSC/ondemand/issues/700
eval "$(dbus-launch --sh-syntax)"

# Disable startup services / session saving / compositing (llvmpipe = CPU GL, laggy over VNC)
xfconf-query -c xfce4-session -p /startup/ssh-agent/enabled -n -t bool -s false
xfconf-query -c xfce4-session -p /startup/gpg-agent/enabled -n -t bool -s false
xfconf-query -c xfce4-session -p /general/SaveOnExit        -n -t bool -s false
xfconf-query -c xfwm4         -p /general/use_compositing   -n -t bool -s false

# Disable useless services on autostart
AUTOSTART="${CONFIG}/autostart"
rm -fr "${AUTOSTART}"    # clean up previous autostarts
mkdir -p "${AUTOSTART}"
for service in "pulseaudio" "rhsm-icon" "spice-vdagent" "tracker-extract" "tracker-miner-apps" "tracker-miner-user-guides" "xfce4-power-manager" "xfce-polkit"; do
  echo -e "[Desktop Entry]\nHidden=true" > "${AUTOSTART}/${service}.desktop"
done

# Run Xfce4 Terminal as login shell (sets proper TERM)
TERM_CONFIG="${CONFIG}/xfce4/terminal/terminalrc"
if [[ ! -e "${TERM_CONFIG}" ]]; then
  mkdir -p "$(dirname "${TERM_CONFIG}")"
  sed 's/^ \{4\}//' > "${TERM_CONFIG}" << EOL
    [Configuration]
    CommandLoginShell=TRUE
EOL
else
  sed -i \
    '/^CommandLoginShell=/{h;s/=.*/=TRUE/};${x;/^$/{s//CommandLoginShell=TRUE/;H};x}' \
    "${TERM_CONFIG}"
fi

# Start up xfce desktop (block until user logs out of desktop)
xfce4-session
