/* BUG-picturepos1opts — DEFAULT= before the value range specification is a
   documented SAS 9.4 PICTURE position-1 format-option ("The DEFAULT, FUZZ,
   MAX, MIN, MULTILABEL, NOTSORTED, and ROUND options are valid before the
   value range specification", Procedures Guide printed p. 1098) opensas
   does not honour — a recognized gap, exit 2. (FUZZ= is honoured:
   proc_format_fuzz.sas.) Typo twin: rc_format_picture_pos1_typo.sas.
   expect-rc: 2 */
proc format;
  picture p (default=5) low-high='99';
run;
