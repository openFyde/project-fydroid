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
