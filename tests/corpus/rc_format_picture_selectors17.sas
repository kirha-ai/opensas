/* BUG-pictureprefix: SAS 9.4 rejects a PICTURE template with more than 16
   digit selectors ("ERROR: Number of digit selectors (17) cannot exceed
   16."); it is the user's error. expect-rc: 1 */
proc format;
  picture big low-high='00000000000000009';
run;
