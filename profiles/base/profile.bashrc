# When project-arcplus is in the active profile chain, let arcplus own all
# packages and patches — skip fydroid's per-package bashrc sourcing entirely.
# The marker is set in project-arcplus/profiles/base/make.defaults.
if [[ "${FYDEOS_PROJECT_ARCPLUS:-0}" == "1" ]]; then
  return 0
fi

arc_stack_bashrc() {
  local cfg cfgd

  cfgd="/mnt/host/source/src/overlays/project-fydroid/${CATEGORY}/${PN}"
  for cfg in ${PN} ${P} ${PF} ; do
    cfg="${cfgd}/${cfg}.bashrc"
    [[ -f ${cfg} ]] && . "${cfg}"
  done

  export ARC_BASHRC_FILESDIR="${cfgd}/files"
}

arc_stack_bashrc
