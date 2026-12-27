#!/usr/bin/env bash
#
# This file is managed by Dogsbody Technology Ltd.
#   https://www.dogsbody.com/
#
# Description:  A script to setup and maintain the dogsbody workstation environment.
#

error ()
{
  echo " "
  echo "  ######  #####   #####    ####   #####  "
  echo "  #       #    #  #    #  #    #  #    # "
  echo "  #####   #    #  #    #  #    #  #    # "
  echo "  #       #####   #####   #    #  #####  "
  echo "  #       #   #   #   #   #    #  #   #  "
  echo "  ######  #    #  #    #   ####   #    # "
  echo " "
  read -r -p "Press enter to continue"
}

waitforapt()
{
  i=0
  tput sc
  while sudo fuser /var/lib/dpkg/lock /var/lib/dpkg/lock-frontend /var/lib/apt/lists/lock >/dev/null 2>&1 ; do
    case $((${i} % 4)) in
      0 ) j="-" ;;
      1 ) j="\\" ;;
      2 ) j="|" ;;
      3 ) j="/" ;;
    esac
    tput rc
    echo -en "\r[${j}] Waiting for other software managers to finish..." 
    sleep 0.5
    ((i=i+1))
  done
}

waitfornetwork()
{
  i=0
  echo "Testing Network Connectivity"
  while ! curl --fail -s -m 3 http://connectivity-check.ubuntu.com/; do
    case $((${i} % 4)) in
      0 ) j="-" ;;
      1 ) j="\\" ;;
      2 ) j="|" ;;
      3 ) j="/" ;;
    esac
    echo -en "\r[${j}] Cannot connect to the Ubuntu repos, retrying... hold 's' to skip or 'q' to quit." 
    read -r -t 0.5 -N1 INPUT
    if [[ $INPUT == "s" ]] || [[ $INPUT == "S" ]]; then
      break
    elif [[ $INPUT == "q" ]] || [[ $INPUT == "Q" ]] ; then
      exit
    fi
    ((i=i+1))
  done
}

SCRIPTDIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null 2>&1 && pwd )"

if [ "${1}" = "subscript" ]; then
  source $SCRIPTDIR/settings.local

  TEMPFILE=$(mktemp)
  echo
  echo "Dogsbody Technology Environment Setup"
  echo "====================================="
  waitfornetwork
  echo
  echo "Getting sudo privilege to install latest updates"
  # Running sudo now so that it's cached
  sudo date
  # If there are problems running `sudo date` then exit.
  if [ ${?} != 0 ]; then
    echo "Issue getting sudo privileges"
    error
    exit 1
  fi
  echo

  # Updating Snaps
  if hash snap 2>/dev/null; then
    echo "Updating Snaps"
    echo "=============="
    sudo snap refresh --color=always --unicode=always --abs-time 2>&1 | tee "${TEMPFILE}"
    [[ ${PIPESTATUS[0]} == 0 ]] || error
    SNAPUPDATE=$(<"${TEMPFILE}")
    echo
  else
    echo "Snap is not installed."
    echo
  fi

  # Updating Flatpaks
  if hash flatpak 2>/dev/null; then
    echo "Updating Flatpaks"
    echo "================="
    sudo flatpak update --noninteractive 2>&1 | tee "${TEMPFILE}"
    FLATPAKUPDATE=$(<"${TEMPFILE}")
    echo
  else
    echo "Flatpak is not installed."
    echo
  fi

  # apt update does not produce an exit codes for some errors
  # we want to pause on warnings and errors too
  echo "Getting Updates"
  echo "==============="
  waitforapt
  sudo apt -o APT::Cmd::Disable-Script-Warning=true update 2>&1 | tee "${TEMPFILE}" || echo E: update failed | tee "${TEMPFILE}"
  if grep -q '^[WE]:' "${TEMPFILE}"; then
    error
  fi
  echo

  # Patching
  echo "Patching"
  echo "========"
  echo '#clear binary::apt::AptCli::Hooks::Upgrade;' | sudo tee /etc/apt/apt.conf.d/99disable-ubuntu-pro-upgrade-message >/dev/null
  waitforapt
  sudo apt -o APT::Cmd::Disable-Script-Warning=true -y dist-upgrade | tee "${TEMPFILE}" || error
  if ! grep -q '^0 to upgrade, 0 to newly install,' "${TEMPFILE}"; then
    INSTALLS=$(tail -4 /var/log/apt/history.log | grep "^Install:" | sed 's|^Install: ||' | xargs -d"," -n2 | column -t | sed 's|^|  |g')
    UPGRADES=$(tail -4 /var/log/apt/history.log | grep "^Upgrade:" | sed 's|^Upgrade: ||' | xargs -d"," -n2 | column -t | sed 's|^|  |g')
  fi
  echo
  
  # Cleanup
  echo "Cleanup"
  echo "======="
  waitforapt
  sudo apt -o APT::Cmd::Disable-Script-Warning=true -y autoremove | tee "${TEMPFILE}" || error
  if ! grep -q '^0 to upgrade, 0 to newly install,' "${TEMPFILE}"; then
    REMOVE=$(tail -4 /var/log/apt/history.log | grep "^Remove:" | sed 's|^Remove: ||' | xargs -d"," -n1 | column -t | sed 's|^|  |g')
  fi
  echo
  
  # Chmod PEM files - Need to ask user where PEM files are stored.. if any..
  echo "Chmodding PEM files"
  echo "==================="
  # Check user set paths to check
  if [[ ! -z ${USER_INPUT_PATHS} ]]; then 
    for USERPATH in ${USER_INPUT_PATHS[@]}; do
      if [ -d "$USERPATH" ]; then
        echo "Checking $USERPATH"
        find "$USERPATH" -type f -name "*.pem" -exec chmod 600 {} + || error
      fi
    done
  fi
  echo

  # add user-local bin to PATH
  echo "Checking ~/.local/bin"
  echo "====================="
  mkdir -p $HOME/.local/bin
  grep -Fqx 'if [ -d "$HOME/.local/bin" ] ; then' $HOME/.bashrc || printf '\nif [ -d "$HOME/.local/bin" ] ; then\n    PATH="$HOME/.local/bin:$PATH"\nfi\n\n' >> $HOME/.bashrc
  echo

  # Backup dotfiles
  echo "Backing up dotfiles to MyFiles/dotfiles"
  echo "======================================="
  "$SCRIPTDIR/backup-dotfiles.sh" || echo "Dotfiles backup failed"
  echo

  # Check we have the latest repo
  echo "Checking workstation tools git repo"
  echo "==================================="
  hash stat
  hash git
  if [ ! -d "$SCRIPTDIR/../.git" ]; then
    echo "Error: $SCRIPTDIR/../ is not a git repo"
    GITUPDATE="false"
    error
  else
    GITUPDATE=$(git -C "$SCRIPTDIR/../" fetch --quiet)
    GITUPDATE+=$(git -C "$SCRIPTDIR/../" diff origin/master --stat)
  fi
  echo

  # Cleanup
  rm "${TEMPFILE}"
  # Swap clear for printing clear char to avoid clearing scrollback
  printf "\33[H\33[2J"
  echo
  if hash toilet 2>/dev/null; then
    echo " Dogsbody Technology" | toilet -F gay -t -f smmono12
  else
    if hash cowsay 2>/dev/null; then
      COWSAY=$(cowsay -l | sed  '1d;s/ /\n/g' | sort -R | tail -1)
      cowsay -f "${COWSAY}" "Welcome ${LOGNAME^} have a productive day."
    else
      echo "Welcome ${LOGNAME^} have a productive day."
    fi
  fi
  echo
  if [[ ${SNAPUPDATE} ]]; then
    echo "Snap updates:"
    printf '%s\n' "${SNAPUPDATE}"
    echo
  fi
  if [[ ${FLATPAKUPDATE} ]]; then
    echo "Flatpak updates:"
    printf '%s\n' "${FLATPAKUPDATE}"
    echo
  fi
  if [[ ${INSTALLS} ]]; then
    echo "Installs:"
    echo "${INSTALLS}"
    echo
  fi
  if [[ ${UPGRADES} ]]; then
    echo "Upgrades:"
    echo "${UPGRADES}"
    echo
  fi
  if [[ ${REMOVE} ]]; then
    echo "Removed:"
    echo "${REMOVE}"
    echo
  fi

  # Final summary and prompt
  if [[ ${GITUPDATE} == "false" ]]; then
    echo "Warning: The workstation-tools repo is no longer git controlled."
  elif [[ ${GITUPDATE} ]]; then 
    echo "The workstation-tools repo is not in-line with master."
    echo "Changes as follow:"
    echo "${GITUPDATE}"
    echo
  fi
  echo
  read -r -p "Press enter key to close"
else
  for i in {1..12}; do
    if command -v ptyxis >/dev/null 2>&1; then
      ptyxis --maximize -- bash -lc "bash \"$0\" subscript" && exit 0
    elif command -v gnome-terminal >/dev/null 2>&1; then
      gnome-terminal --maximize -- bash -lc "bash \"$0\" subscript" && exit 0
    else
      echo "No supported terminal emulator found" >&2
      exit 1
    fi
    sleep 5
  done
  exit 1
fi

