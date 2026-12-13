/* BUG-pictureoverflowpanic (QA fuzz tick158): a PICTURE applied to a value
   whose scaled magnitude is >= 2^64 (~1.84e19) must NOT panic the interpreter
   (@intFromFloat overflow in renderPicture). SAS 9.4 writes a value scaled
   to 1E16 or more in an E-notation form threaded through the selectors
   ('99999' → " 1E20"), which opensas does not implement: a loud gap (ERROR,
   exit 2, BUG-pictureprefix) with the field filled by asterisks, never
   digit-truncated zeros. Fires on the default truncate path AND the (round)
   path. In-range values render unchanged.
   expect-rc: 2 */
proc format;
  picture pb low-high='99999';
  picture pp low-high='00000' (prefix='$');
  picture pr low-high='009.9' (round);
run;
data _null_;
  huge = 1e20;
  put huge pb.;   /* overflow → asterisks, no panic */
  put huge pp.;   /* overflow → the whole width-5 field asterisks */
  put huge pr.;   /* overflow on the (round) path → asterisks */
  ok = 42;
  put ok pb.;     /* in-range control, zero-fill → 00042 */
  put ok pp.;     /* in-range control, suppression+prefix →    $42 */
run;
