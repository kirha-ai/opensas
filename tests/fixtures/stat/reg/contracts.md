# REG test reference mathematics

These formulas are used by `src/stat/reg_persistence_tests.zig` and the
`persist_reg_*` corpus fixtures. They depend on the SAS input data, not measured
differences from an implementation. The source is SAS/STAT 15.4, Chapter 105:
Getting Started (physical pp.8540–8558), WEIGHT and OUTEST/COVOUT (8599–8607),
and ridge computations/example (8648–8649, 8719–8723). Linear model moments
are in Chapter 4 (65–80). There is no random sampling or seed normalization.

## Population residual sums

The complete common executable body of REG001, REG002, REG003, REG004 and
REG006 is `tests/corpus/persist_reg_population.sas`; only their descriptive
ticket comments were consolidated. The distinct BY program is retained in
`persist_reg_reg001_statement_by.sas`. All input observations, options and
statements are retained. Full whitespace token sequences preserve the original
expected output except the following two explicitly named scalar fields.

For the 22 decimal populations divided by 1000, let X have columns (1,Year)
or (1,Year,Year²), with Year=1790,1800,...,2000. Test-only reduced i256 rational
arithmetic computes G=(X'X)^-1, beta=G X'y and r=y-X beta, and verifies **every**
component of X'r is exactly zero. In particular sum(r)=0. Production continues
to use scaled QR; no reference solver is used in production.

Let u=2^-53 and gamma(k)=ku/(1-ku). Define

```
W = sum_i (|y_i| + sum_j |X_ij beta_j|)
R = sum_i |r_i|
E = gamma(2p+2) W
B = E + gamma(n-1) (R+E)
```

The first term budgets input/coefficient representation, p prediction products
and additions, and response subtraction; the second budgets sequential residual
summation. This is an invariant acceptance budget for these data, not a claim
that every ill-conditioned QR fit attains it. The independent 24 scaled/centered
fits in `reg_orthogonality_tests.zig` also check each prediction and all normal
equation components, so cancellation alone cannot conceal a wrong fit.

For the linear model W=107382.13120496894, R=463.416 and
B=7.261130843592319e-11. For the quadratic model W=2009103.8050512422,
R=40.02019424054207 and B=1.7845359484002278e-9. Only the
`Sum of Residuals` values in Population Output Statistics for MODEL1 and
MODEL1.1 use `0~B`. Their original values (0 and -4.4596E-11) both lie within
the respective independent zero bounds. All other tokens remain exact.
Tests pin the fields' contexts, multiplicity, model/dependent names and both
persisted tolerances, and reject out-of-bound/missing/extra sums, missing values,
renamed parameters, changed ANOVA numbers and deleted headings.

The full stderr contract retains the two disabled-graphics warnings and the
intervening ADD notes, in order: `Variable YearSq is added.` and
`Due to an ADD statement, the model label is now MODEL1.1.` Both note bodies
occur verbatim in the original SAS reference logs. OpenSAS emits the notes
at the ADD token's location (`reg.zig` Session.edit); for the macro-expanded
interactive slice that location is `NOTE(expanded L2):`. The warning producer
uses location zero (`reg_parse.zig`), so its prefix is exactly `WARNING:`.
The corpus compares this entire four-message stderr sequence, including these
location prefixes; it does not discard notes or allow extra diagnostics.

## Weighted coefficient and covariance output

The complete COMMON004 SAS input lives in
`tests/corpus/persist_reg_common004_weighted_linear_moments.sas`.
`common004_original.txt` is its SAS expected listing with trailing whitespace
trimmed only (all tokens unchanged), shared by
the precision and identity tests; it is not implementation output.
The 94 REG listing tokens and every PRINT header, row identity, missing marker
and dependent-variable cell are exact. Only 16 BEST32 values (RMSE and three
parameters in each of four rows) use numerical bounds.

For the input's 12 observations and three columns, exact arithmetic gives

```
A = X'WX = [[16,104,46],[104,864,366],[46,366,164]]
beta = (431/296,2693/1480,237/370)
SSE = 5213/370; m = MSE = 5213/3330
G = inverse(A); C = m G
C = [[224159/438080, -57343/3942720, -36491/328560],
     [-57343/3942720, 662051/19713600, -349271/4928400],
     [-36491/328560, -349271/4928400, 245011/1232100]]
```

The tests rederive these from the corpus DATALINES and check AG=I, A beta=X'Wy
and X'Wr=0 in exact rational arithmetic. Conversion to f128 uses two u128 limbs
to avoid unsupported LLVM i256 float conversion. The subsequent budget
evaluation uses f128, whose rounding is negligible at the binary64 budgets.

Componentwise bounds (all scales use the independent reference) are

```
d_i = gamma(6p+2) (|y_i| + sum_j |X_ij beta_j|)
E_j = sum_i |w_i X_ij| d_i
      + gamma(7n+2) (sum_i |w_i X_ij r_i| + sum_i |w_i X_ij| d_i)
B_j = sum_k |G_jk| E_k
q_i = sum_j |X_ij| B_j
Q = B' |A| B
T = sum_i w_i (2 (|r_i|+q_i) d_i + d_i²)
S = Q + T + gamma(8n+2) (SSE+Q+T)
M = S/(n-p) + gamma(1) m
R = M/(sqrt(m)+sqrt(m-M)) + gamma(1) sqrt(m)
H_kj = gamma(6p+2) (sum_l |A_kl C_lj| + m delta_kj)
V_ij = sum_k |G_ik| H_kj + |G_ij| M + gamma(1) |C_ij|
```

The operation counts allow one product and up to five compensated accumulation
operations per term, two final conversion/subtraction operations, an additional
weight multiplication in the normal product, and eight operations per weighted
squared residual. X'Wr=0 cancels the first-order coefficient perturbation in
SSE; inverse propagation retains componentwise conditioning rather than applying
a blanket relative tolerance. These are acceptance budgets, not universal QR
forward-error guarantees.

For each printed cell, add half the last decimal unit of the **immutable SAS
cell** to its B_j, V_ij or R. Corpus targets are the independent exact fraction
(80-decimal-digit square root for RMSE), not the observed SAS or OpenSAS value.
The tests check every persisted target and bound against their own derivation.
Both original SAS and actual BEST32-formatted OUTEST values must satisfy these
bounds; actual printed precision cannot be reduced to enlarge the allowance.
Separate printed-value certificates check A beta=b and AC=mI, including all
off-diagonal entries, with only the reference decimal quantization propagated.
Mutation checks reject wrong model/type, removed type, changed covariance,
coarsened precision and corruption of every covariance entry.

## Ridge data contracts

`ridge_original.sas` is the complete original REG005 input. Its data and both
PROC REG statements feed the default unit test; it is not a passing listing
golden. Existing `reg_ridge.zig` tests independently check the orthogonal k=0/1
solutions and transformations. The persistence test checks 23/12 OUTEST rows,
13 columns, identities/missingness, all 11 constants and stored coefficients,
VIF and RMSE against all ridge metadata points, plus five SVG objects, panel
counts, series counts and residual-point counts. For every point it independently
reevaluates source-row residuals and checks SSE and RMSE²=SSE/(16-6). The 1e-10
relative cross-check budgets cancellation when recovering residuals from raw
temperature and temperature-squared coefficients; it is not a tolerance on a
SAS expected listing. The additional whole-path test parses the public decimal inputs as f128,
constructs C=Z'Z and r=Z'yc, and solves each of the 11 systems independently by
pivoted Gauss-Jordan elimination. It checks every coefficient, standardized
coefficient, VIF=diag(G C G), SSE and RMSE, where G=(C+kI)^-1.

Let e=gamma(8np+16p²+32), n=16, p=5. The binary64 accuracy contract budgets
centering/scaling, factorization/crossproducts and final conversions. Unit-norm
columns give elementwise perturbation allowances |dC|<=e and |dr|<=e||yc||₂.
Set h=p e ||G||inf < 1. Each inverse-entry budget is

```
dG_ij = sum_lm |G_il| e |G_mj| / (1-h)
dg_j = sum_l |G_jl| e (||yc||₂+sum_m |g_m|) / (1-h)
```

Coefficient bounds rescale dg by predictor scales and propagate centering into
the intercept. VIF bounds propagate dG, e, dG through the product G C G.
Residual evaluation propagates every coefficient bound; SSE uses
sum(2 |residual| prediction_bound + prediction_bound²) plus accumulation error.
RMSE uses the square-root difference identity. These are independently specified
accuracy budgets, not a universal forward-error theorem for every QR problem.
The executable derivation does not measure production discrepancies. It includes
out-of-bound scalar corruption checks. The source has no randomized inputs.

## Incomplete principal components

SAS/STAT 15.4 physical pp.8562 and 8648–8649 specifies omission of the m smallest
eigenvalues of the centered, scaled predictor crossproduct matrix. For retained
eigenvectors V and eigenvalues L, coefficients on standardized columns are
V L^-1 V' Z'yc; variance inflation factors are diag(V L^-1 V'). Coefficients
are rescaled to original predictor units and the intercept restores the means.
Residual mean square uses the retained submodel residual degrees of freedom.

The permanent IPC tests use four rows X=[(-2,-1),(-1,-2),(1,2),(2,1)] and
y=(6,8,10,16). Here X'X=[[10,8],[8,10]], the normalized eigenvalues are
1.8 and .2 with eigenvectors (1,1)/sqrt(2) and (1,-1)/sqrt(2).
The full beta=(10,3,-1), SSE=4. Omitting the smaller eigenvalue gives
beta=(10,1,1), SSE=20 and residual DF=2; omitting both gives the sample mean,
SSE=56 and residual DF=3. VIFs are respectively 25/9, 5/18 and zero.
The numerical and typed OUTEST tests derive their expected values from these
identities, and test parser/diagnostic boundaries through the captured reporter.
A cut inside a repeated eigenspace has no unique retained subspace; the current
producer reports a visible implementation gap instead of choosing an arbitrary
basis. Ordinary zero-omission and omit-all endpoints do not need a cut choice.

## Equality-restricted least squares

SAS/STAT 15.4 physical pp.8593–8595 specifies linear equations on MODEL
parameters, replacement of earlier RESTRICT statements, and Lagrange parameter
inference using a beta distribution. For a full-column-rank weighted design,
write G=(X'WX)^-1, H=R G R', d=R beta_hat-r. Then

```
lambda = H^-1 d
beta_R = beta_hat - G R' lambda
G_R = G - G R' H^-1 R G
MSE_R = (y-X beta_R)' W (y-X beta_R)/(N-p+q)
Cov(beta_R) = MSE_R G_R
Cov(lambda) = MSE_R H^-1
```

The tests use the same four-row two-predictor design described above. With
z=0, beta_R=(10,11/5,0), SSE=38/5, DF_R=2 and MSE_R=19/5.
G_R=diag(1/4,1/10,0), lambda=-18/5 and SE(lambda)=sqrt(342)/5.
Releasing a single constraint while retaining the others yields an independent
one-degree-of-freedom extra sum of squares. Therefore
lambda_i²/(H^-1)_ii / SSE_R = t_i²/DF_R has a
Beta(1/2,(DF_R-1)/2) distribution. The test with DF_R=2 uses the independent
closed-form arcsine CDF of Beta(1/2,1/2), rather than the production beta routine.
The KKT stationarity equation X'W(y-X beta_R)=R'lambda, every supplied
constraint, the zero constrained covariance R Cov(beta_R)=0, and the quadratic
minimum against perturbed feasible vectors are checked separately.

A directly fixed parameter has exact zero covariance; its individual 0/0 t
statistic is undefined. The producer enforces that mathematical identity rather
than computing a spurious finite statistic from cancellation remnants. Uniform
precision weights and FREQ replication have distinct residual degrees of
freedom; durable tests verify both rescalings. The CLI fixture
`stat_reg_restrict_single.sas` asserts the complete coefficient/covariance output
at five decimal places from these hand-calculated values.

Real SAS 9.4 (probe 2026-11-28) contradicts the guide's "each RESTRICT replaces
any previous RESTRICT" within one RUN group: `restrict x=0; restrict z=0;`
applies both, exactly as `restrict x=0, z=0;`. Replacement is only observed
across RUN groups (interactive RESTRICT, still a loud gap). With x=z=0 the model
is y=b0: b0=10, SSE=SST=56, DF 3, MSE=56/3, var(b0)=14/3; X'r slopes=(22,14)
give lambda=(22,14) with SE sqrt(560/3) (`stat_reg_restrict_linear.sas`). SAS
scans equations in order; a later equation dependent on earlier ones (redundant
`x=0, 2*x=0` or inconsistent `x=0, x=1`) is listed `RESTRICT 0 0 0 . .` and not
applied (`stat_reg_restrict_redundant.sas`). Where SAS prints roundoff for a
fixed parameter (4.50257E-16, SE 0, Infty, <.0001) or a zero model SS
(1.42109E-14), the fixtures assert the exact zeros.

An applied equation involving INTERCEPT switches SAS to the NOINT-form ANOVA
with "NOTE: Restrictions on intercept. R-Square is redefined.": Uncorrected
Total DF n, Model DF p-q, R²=1-SSE/USS, adjusted R²=1-(SSE/USS)·n/DF_E, and
`.` for model SS/MS/F/R² when SSE>USS (`stat_reg_restrict_intercept.sas`, five
all four steps checked token by token against SAS). A restriction-fixed
nonzero parameter has SE exactly 0, so t=±Infty, Pr<.0001. Interactive RESTRICT
after RUN replaces the earlier restrictions, prints nothing at RUN and is listed
by PRINT; DELETE of an unrestricted variable keeps the remaining restriction
(`stat_reg_restrict_interactive.sas`).

Aliased models (SAS 9.4 probes 2026-11-28, `stat_reg_restrict_aliased.sas`).
The applied set is chosen by the same in-order scan of H=RGR' with the
generalized inverse G (zero rows for aliased columns), so equations that only
involve aliased parameters (`w=1, u=0`) are listed `RESTRICT 0 0 0 . .` and a
redundant later equation is not applied. When the applied rows make the
bordered matrix [X'WX R'; R 0] nonsingular, its inverse gives b, lambda,
Cov(b) (leading block) and Var(lambda) (minus the trailing block); every DF is
1 and no rank note is listed. For `model y=x z w; restrict x=0` on the
four-row sample (w=x+z) this gives by hand intercept 10, z -4, w 3, SSE 4 on
1 DF. A non-estimable equation has an identically-zero multiplier (zero
variance); SAS lists its residue (-6.2172E-16 with `.` SE, or 9.2855E-16 /
SE 1.851004E-7 / 0.00 / 1.0000*), opensas lists `0 . . .`, the same
exact-zero convention as fixed parameters. Estimable equations (rows of R in
the row space of X'WX: `intercept=10`, `x=z`) keep the aliasing, and the G
projection is exact (0 rows and B labels as unrestricted). An equation that
only partly resolves the aliasing (two aliases, `x=0`: SAS re-sweeps w, keeps
`u = - 2 * z + w`) is a loud gap (`stat_reg_restrict_gaps.sas`).

NOINT (probes N1/N2/D6/P5, `stat_reg_restrict_noint.sas`): every NOINT
listing, raw or restricted, prints "NOTE: No intercept in model. R-Square is
redefined." after the observation counts and before any Weight line; the
fully constrained NOINT fit has Model DF 0 and missing MS/F/p. DELETE scans
its list in order and stops at the first restricted variable with the ERROR;
variables before it are deleted (`stat_reg_restrict_delete_mixed.sas`).

## Model selection on finite candidate sets

SAS/STAT15.4 physical pp.8613–8617 defines the nine selection methods,
Cp=SSE_p/MSE_full-(N-2p), and adjusted R²=1-(N-i)(1-R²)/(N-p), where i
indicates an intercept. Option definitions and defaults are on physical
pp.8578–8587. The selection tests use an eight-row Walsh design with mutually
orthogonal intercept,x,z,w and residual x*z, each of squared norm8. For

```
y = 10 + 4x + 2z + w/4 + x*z
SST = 337/2
SSE_subset = 8 + sum(omitted predictor contributions: 128,32,1/2)
MSE_full = 8/(8-4) = 2
```

These identities specify every subset's SSE, R², adjusted R² and Cp, independently
of the selection implementation. All seven nonempty candidate masks are checked,
including output ordering, BEST per size versus BEST globally, forced INCLUDE,
START/STOP, and SIGMA overriding the full-model residual standard deviation.
The eight-model CLI corpus covers every selection method other than NONE;
its complete14-row coefficient/criterion output follows these equations.
A row missing any full candidate variable is excluded even when a subset omits
that variable, so different subsets cannot select on different response samples.

Forward and backward single-variable decisions use the relevant partial F,
(extra SSE)/(residual MSE of the larger model). Their p-values are checked by an
independent trigonometric integral: with theta=atan(sqrt(F/nu)), the F(1,nu)
tail is the normalized integral of cos(theta)^(nu-1) from theta to pi/2.
An integration-by-parts recurrence evaluates it without calling the production
incomplete-beta function. Tests cover the documented defaults, MAXSTEP, START,
INCLUDE, threshold stops, exhaustion, and the stepwise just-removed stop.
Uniform precision-weight scaling leaves partial F and Cp unchanged; replication
changes N, residual DF and the entry significance, and has a separate test.

MAXR and MINR are tested on correlated candidates formed from orthogonal
u,v,w,uv: X1=2u+v+w/2, X2=v, X3=u, Y=10+2u+v+uv/4. Starting with X1,X2
has SSE81/34. Swapping X2 for X3 gives SSE21/10; swapping X1 for X3 gives
SSE1/2. MAXR takes the larger improvement directly (masks3->6); MINR takes
the smaller positive improvement first (3->5->6). Both comparisons inspect all
available exchanges, and INCLUDE prevents removal of forced columns.

For these small binary-exact designs, the scalar regression checks use the
binary64 budget gamma(8*n*p²) times max(1,abs(reference)), n=8,p=4, covering
normalization and the two projection sweeps plus criterion propagation. The
reference criteria are algebraic; the error budget is not fitted to observed
implementation differences. Exact or numerically unresolved criterion ties are
reported visibly rather than assigned an unverified SAS ordering.

## Multivariate hypotheses

REG MTEST follows SAS/STAT15.4 physical pp.8588–8589 and8644–8647. With
shared complete-case X, response coefficient matrix B, residual matrix R,
precision/frequency weights W, and hypothesis (L B-c j) M=0, tests verify

```
E = M' R' W R M
H = D' (L G L')^-1 D,  D=(L B-c j)M,  G=(X'WX)^-1
```

The scalar distribution transforms are the guide's formulas on physical
pp.113–114 (printed101–102), inspected visually to preserve the fractions.
The Hotelling-Lawley computation uses 1/(b-1) directly, avoiding the removable
singularity of intermediate b at n=1. Rank-one hypothesis/response cases use
exact F; general default tests retain the specified approximations and Roy's
upper-bound note. Wilks' exactness note is limited to min(p,q)<=2.

The corpus's eight-row Walsh example has y1=10+2x+z+xz and
y2=20+x+3z+w, with x,z,xz,w pairwise orthogonal of squared norm8.
Thus E=8I and H=[[40,40],[40,80]], v=5, eigenvalues=(15±5sqrt(5))/2,
Wilks=1/41, Pillai=65/41, Hotelling-Lawley=15. All four F probabilities have
independent closed forms: I_z(a,2)=(a+1)z^a-a z^(a+1), or I_z(a,1)=z^a.
The y1-y2 contrast gives E=16,H=40 and exact F(2,5)=6.25 for all four tests.
A nonzero constant is subtracted from every response before applying M; a
zero-sum response contrast therefore cancels the shared constant.

Only the two zero off-diagonal E cells in the complete CLI listing use bounds.
For u=2^-53 and gamma(k)=ku/(1-ku), let
r=gamma(192)*24+gamma(8)*49, accounting for the8x3 orthogonal fit and
three-term prediction on max response25 and max coefficient L1 norm24.
The cross-error-product budget is B=8*(2r+r²)+gamma(32)*(8+8*(2r+r²)).
All other corpus tokens retain their independently derived display precision.
The executable test pins both tolerance fields to this calculation.

A third response y3=30+3x+2z+xw gives E=8I3 and
H=[[40,40,64],[40,80,72],[64,72,104]], with roots25,3,0. This checks the
Cholesky-whitened Jacobi path and fractional Hotelling-Lawley DF20/7.
Independent finite beta-density integrals verify fractional-DF probabilities.
An invertible response mixing transformation checks generalized-root invariance.

The published Morrison example's matrices, S154 Figure105.52 physical
pp.8646–8647, give E=[[94.5,76.5],[76.5,114]] and
H=[[301,97.5],[97.5,109/3]], v=18. Independent rational algebra gives
Wilks=59049/350170, Pillai=154141/175085, Hotelling=30440/6561,
det(E^-1 H)=17161/59049 and Hotelling-Lawley denominator DF524/27.
The tests check these identities and the published8-decimal statistics using
only half a unit of printed precision. No seeded input is used as a golden.

## Shared TEST and the REG consumer

Chapter20 TEST (S154 physical pp.545–546) specifies effect tests for ICPHREG,
LIFEREG, ORTHOREG, PLM, PROBIT, SURVEYPHREG and SURVEYREG (and RELIABILITY
in SAS/QC). REG and GLM have different TEST statements. The REG consumer here
follows physical pp.8598–8599 and does not accept HTYPE/DDF/CHISQ options.
The shared effect API applies TypeIII by default, maps TypeI/II/III tests to
Tests1/Tests2/Tests3 and coefficient displays to Coef, and retains procedure
applicability, E/E1/EI/E2/EII/E3/EIII, INTERCEPT, fractional DDF/DF and missing
DDF-list positions. An unavailable producer matrix is distinct from a supplied
zero-rank matrix; it cannot be substituted by an empty or fabricated hypothesis.

For real fitted beta, symmetric generalized covariance kernel G, scale s²,
and supplied L beta=c, let T=L G L' and d=L beta-c. The shared engine checks
estimability using the established COMMON009 orientation: alias[j*p+k] stores
H transpose for H=G X'WX, so projected L_j=sum_k L_k*alias[j*p+k]. A reflexive
g2 is sufficient; Moore-Penrose is not required. Each hypothesis row is
standardized by sqrt(T_ii) before rank-revealing elimination, preserving results
under arbitrary nonzero row scaling. The caller supplies both rank and
estimability tolerances. Consistent redundant equations reduce rank; an
inconsistent residual equation returns a distinct missing-inference status.

```
SS = d' T^- d
Wald = SS/s²
F = Wald/rank(T)
p_F = I_(ddf/(ddf+Wald))(ddf/2,rank(T)/2)
```

The chi-square tail uses rank(T) degrees of freedom. Missing scale/denominator
DF, nonestimability, zero-rank hypotheses and estimable zero SS remain distinct.
For the actual four-row two-predictor fit beta=(10,3,-1), SSE=4 and SST=56,
the joint slope test has SS52, F(2,1)=6.5, p=sqrt(1/14), and chi-square2
survival exp(-6.5). DDF=4.7 changes the F probability to
(4.7/(4.7+13))^(4.7/2), while leaving F and the chi-square result unchanged.
The complex row 2*x-3*z=5 has variance factor113/18 and SS288/113; its
F(1,1) tail is independently checked against the Cauchy arctangent formula.

For x,z with crossproduct[[10,8],[8,10]], TypeI x tests the full-parameter
function x+0.8z and gives SS48.4; TypeIII x tests x alone and gives SS32.4.
The effect API evaluates these actual fitted-model hypotheses, rather than
feeding every type the same result. A real aliased three-level CLASS design
with observations(1,3),(4,6),(7,9) gives between-cell SS36, MSE2 and F(2,3)=9.
Its two-row estimable contrast matrix, overall-mean intercept and coefficient
report dimensions are checked under the actual ordered g2 fit. Column-order
changes in an aliased regression preserve the estimable joint result.

Nested effect references use the COMMON007 canonical form A(B C), keeping
crossed factors and nesting factors separate while matching factor order and
case independently. Repeated covariates retain their multiplicities. A balanced
actual A(B) design with four cell means2,5,8,11 (two observations each) supplies
two within-B contrasts: nested SS18, residual MSE2, F(2,4)=4.5 and p=16/169.

## REG TEST intermediate calculations and interactive execution

SAS/STAT15.4 physical pp.8598–8599 defines TEST PRINT's covariance T=L G L',
bordering difference d=L beta-c, inverse T^-1 and bordering solution T^-1 d.
The object names TestCov and InvTestCov are listed on physical p.8669. The
native presentation displays every matrix cell and its corresponding bordering
vector, using scientific notation with twelve mantissa decimals. An ordinary
inverse requires independent hypothesis rows; a consistent dependent system
instead has a quadratic form defined through rank reduction.

For the actual four-row two-predictor fit above, T=[[5/18,-2/9],[-2/9,5/18]],
d=(3,-1), T^-1=[[10,8],[8,10]] and T^-1 d=(22,14). Matrix multiplication
checks T*T^-1=I and d' T^-1 d=52. Rescaling the first hypothesis by1000 and
the second by1/1000 changes the solution to(.022,14000) without changing SS.
The single affine row2*x-3*z=5 gives T=113/18,d=4,inverse=18/113 and
solution=72/113. Native expected numeric tokens are independently rounded from
these rational values, not generated from interpreter output.

Interactive TEST is documented on physical p.8610. The implementation computes
the current model when the statement is reached, emits only that test, and does
not repeat it at RUN. A later ADD changes the fitted covariance: testing x before
adding z gives SS48.4,F(1,2)=242/19; testing both after ADD gives SS52,F(2,1)=6.5.
Labels are admitted only in active REG TEST continuations. Invalid syntax does
not advance numbering or publish a partial test; BY interactivity remains disabled.

## REWEIGHT geometry and deferred recomputation

SAS/STAT15.4 physical pp.8595–8598 and8636–8642 separates current private
precision weights from the last fitted model used by diagnostic conditions.
Changing weights must not change DATA rows. REFIT changes numerical results
without publishing a listing or OUTEST; PRINT and TEST use the current weights.
A condition uses its own response's diagnostic values before the selected rows
are unioned across responses. Option-only changes reuse selected observation IDs,
not a newly evaluated version of the old condition.

For x=(0,1,2,3,4), y=(1,2,2,4,8), the all-row line is beta=(1/5,8/5),
SSE=28/5, residual DF3 and residuals=(.8,.2,-1.4,-1,1.4). Removing observation5
from the analysis gives beta=(.9,.9), SSE=.7 and residual DF2. Therefore the
condition residual<-1.2 selects observation3 before REFIT but not after REFIT.
Giving observation5 precision weight.5 instead yields beta=(.4,1.4), SSE=4.2.
Uniform FREQ2 replication of the four retained rows leaves the coefficients
unchanged but gives SSE1.4 and residual DF6, rather than precision-weight DF2.

For positive fitted precision weight w and weighted leverage h, residual standard
error is sqrt(MSE*(1-h)/w), STUDENT=r/STDR, CookD=w*r²*h/(rank*MSE*(1-h)²),
and RSTUDENT uses deleted MSE=(SSE-w*r²/(1-h))/(DF-1). The manual small design
has CookD1.96875 and RSTUDENT=sqrt(14) at observation5. Unit leverage makes these
standardizations undefined; missing values retain SAS's numeric missing ordering.
RESET restores the original WEIGHT value (or1), not necessarily the last weight.
UNDO restores the saved previous weight vector while preserving the last fit
until the next explicit or implicit refit. Model revisions count REWEIGHT calls.

## Collinearity and influence diagnostics

SAS/STAT15.4 physical pp.8624–8629 defines scaled-crossproduct eigenvalues,
condition indices and variance proportions, and the leave-one-observation
influence statistics. COLLIN scales the fitted design's crossproduct to unit
diagonal; COLLINOINT first projects out the intercept. With eigenpairs(lambda,v),
CI_k=sqrt(lambda_max/lambda_k), and the fraction for parameter j/component k is
(v_jk²/lambda_k)/sum_l(v_jl²/lambda_l). The common scale and parameter units
cancel in that fraction. E=I in the existing characteristic solver gives the
required ordinary orthonormal eigenvectors without altering its algorithm.

For centered columns with squared norms10 and crossproduct8, eigenvalues are
1.8,.2, condition indices1,3 and each parameter's proportions are.1,.9. The
columns128u+v and128u-v, for orthogonal unit-sign u,v, have eigenvalues
32768/16385 and2/16385, condition index128, and small-root proportions
16384/16385. Precision-weight crossproducts are compared with literal repeated
rows; intercept adjustment is separately invariant to predictor translation.

For one deleted observation with precision weight w, residual r, weighted
leverage h and G=(X'WX)^-1:

```
PRESS residual = r/(1-h)
beta-beta_deleted = G*x*w*r/(1-h)
SSE_deleted = SSE-w*r²/(1-h)
MSE_deleted = SSE_deleted/(DF_error-1)
RSTUDENT = sqrt(w)*r/sqrt(MSE_deleted*(1-h))
DFFITS = RSTUDENT*sqrt(h/(1-h))
DFBETAS_j = (beta_j-beta_deleted_j)/sqrt(MSE_deleted*G_jj)
COVRATIO = (MSE_deleted/MSE)^rank/(1-h)
```

The weighted identities are checked against every explicit deleted weighted fit
and its actual covariance determinant, not merely against the same formulas.
Frequency aggregation requires a separately defined deletion unit. Unit leverage
causes rank loss on deletion; undefined statistics remain missing, not zero.

The five-row line x=(0,1,2,3,4), y=(1,2,2,4,8) has last-row h=.6,
RSTUDENT=sqrt(14), DFFITS=sqrt(21), CookD=63/32, COVRATIO=45/512,
DFBETAS=(-7/sqrt(21),sqrt(14)) and total PRESS16805/784. The paired four-corner
example has beta=(10,3,-1), SSE8, residual DF5, all h=3/8 and residuals±1.
Every deleted MSE is8/5, hence RSTUDENT=±1, COVRATIO=8/5, DFFITS=±sqrt(3/5)
and total PRESS512/25. Its expected listing uses these independent exact values.
Only the residual sum, exactly zero with an intercept, uses a bound:
E=gamma(8)*208 and B=E+gamma(7)*(8+E), where208 is the exact sum of response
and fitted-term magnitudes. The sole persisted tolerance is pinned by a Zig test.
