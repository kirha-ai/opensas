/* GAP-includemacrovar (GH#117): a QUOTED %include path must expand &macro-vars
   before the file is opened. Previously handleInclude lifted the quoted text
   verbatim with no macro pass over the PATH (only the included file's own
   TEXT got one) — "&DIR./inc.sas" was looked up literally and failed.
   Verified on a real SAS 9.4M9 instance: %include "&DIR./inc.sas"; resolves,
   the file is included and runs, &syserr=0.
   Two boundaries pinned alongside the fix: a quoted path with NO macro var
   (pre-existing behavior, must keep working) and a bare fileref token built
   from a macro var (the bare branch must resolve &vars consistently with the
   quoted one — same resolveText() call now covers both). */
%let DIR = tests/corpus/includes;
%include "&DIR./inc_macrovar_a.sas";

%include "tests/corpus/includes/inc_macrovar_b.sas";

%let FREF = incmvref;
filename &FREF "tests/corpus/includes/inc_macrovar_c.sas";
%include &FREF;
filename &FREF clear;
