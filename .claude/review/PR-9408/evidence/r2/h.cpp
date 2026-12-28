#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cassert>
#include <cstdlib>
typedef unsigned __int128 uint128_t;
#define DB_NUMERIC_BUF_SIZE 17
#define NUMERIC_AS_WORDS 3
#define NUMERIC_AS_WORD_BYTES 24
#define NUMERIC_POW10_U128_MAX 38
#define NO_ERROR 0
#define EXPR_BATCH_FALLBACK 1
#define EB_ALL_FALSE 1
#define EB_ALL_TRUE 2
enum { DB_TYPE_NUMERIC, DB_TYPE_BIGINT };
enum { R_EQ, R_NE, R_LT, R_LE, R_GT, R_GE };
struct DB_VALUE { int type; unsigned char buf[17]; int scale; bool neg; };
struct NUMERIC_AGG_EXPR_VAL { uint128_t coefficient; int scale; bool is_negative; };
struct EB_LEAF { int rel_op, k_op, k_all; struct { __int128 n; } k; };
#define DB_VALUE_DOMAIN_TYPE(v) ((v)->type)
#define DB_IS_NULL(v) false
static const unsigned char *db_locate_numeric (const DB_VALUE *v) { return v->buf; }
static int db_get_numeric_scale (const DB_VALUE *v, void *) { return v->scale; }
static bool numeric_is_negative (const DB_VALUE *v) { return v->neg; }
static bool expr_numeric_cmp_const_ok (const DB_VALUE *) { return true; }
static bool numeric_agg_expr_from_int_dbv (const DB_VALUE *, NUMERIC_AGG_EXPR_VAL *) { abort (); }
static void numeric_bytes_to_words (const uint8_t *s, int, uint64_t *d, int, int) { for (int i = 0; i < 3; i++) d[i] = 0; for (int i = 0; i < 17; i++) { int w = i == 0 ? 0 : 1 + (i - 1) / 8; d[w] = d[w] << 8 | s[i]; } }
struct T { uint128_t value[39]; T () { value[0] = 1; for (int i = 1; i < 39; i++) value[i] = value[i - 1] * 10; } } numeric_pow10_u128;
static void
numeric_agg_expr_make (NUMERIC_AGG_EXPR_VAL * out, uint128_t coefficient, int scale, bool is_negative)
{
  out->coefficient = coefficient;
  out->scale = scale;
  out->is_negative = (coefficient != 0) ? is_negative : false;
}
bool
numeric_agg_expr_from_dbv_to_scale (const DB_VALUE * dbv, int scale, NUMERIC_AGG_EXPR_VAL * out, bool * dropped)
{
  uint64_t words[NUMERIC_AS_WORDS];
  int dbv_scale, i;

  assert (dbv != NULL && DB_VALUE_DOMAIN_TYPE (dbv) == DB_TYPE_NUMERIC && !DB_IS_NULL (dbv));

  numeric_bytes_to_words (db_locate_numeric (dbv), DB_NUMERIC_BUF_SIZE, words, NUMERIC_AS_WORDS, NUMERIC_AS_WORD_BYTES);
  dbv_scale = db_get_numeric_scale (dbv, NULL);
  *dropped = false;
  while (words[0] != 0 && dbv_scale > scale)
    {
      uint64_t digit = 0;

      for (i = 0; i < NUMERIC_AS_WORDS; i++)
	{
	  const uint128_t part = ((uint128_t) digit << 64) | words[i];

	  words[i] = (uint64_t) (part / 10);
	  digit = (uint64_t) (part % 10);
	}
      *dropped = *dropped || digit != 0;
      dbv_scale--;
    }
  numeric_agg_expr_make (out, ((uint128_t) words[1] << 64) | words[2], dbv_scale, numeric_is_negative (dbv));
  if (words[0] != 0)
    {
      /* numeric_agg_expr_make () saw the low words only, which may be zero */
      out->is_negative = numeric_is_negative (dbv);
      return false;
    }
  return true;
}
static int
eb_num_leaf_constant (EB_LEAF * leaf, const DB_VALUE * k, int col_scale)
{
  NUMERIC_AGG_EXPR_VAL nv;
  uint128_t q, r;
  __int128 kv;
  int d;
  bool fits, inexact = false;	/* inexact: f > 0 */

  if (!expr_numeric_cmp_const_ok (k))
    {
      /* a guard: the constant is of the type the plan was compiled for (expr_numeric_cmp_const_ok ()) */
      return EXPR_BATCH_FALLBACK;
    }
  leaf->k_op = leaf->rel_op;
  leaf->k_all = 0;
  fits = (DB_VALUE_DOMAIN_TYPE (k) == DB_TYPE_NUMERIC)
    ? numeric_agg_expr_from_dbv_to_scale (k, col_scale, &nv, &inexact) : numeric_agg_expr_from_int_dbv (k, &nv);
  d = col_scale - nv.scale;
  /* |K| * 10^d >= 10^38; a coefficient that does not fit is above 10^38 by itself, and has d >= 0 */
  if (!fits
      || (d >= 0 && nv.coefficient != 0
	  && (d > NUMERIC_POW10_U128_MAX || nv.coefficient >= numeric_pow10_u128.value[NUMERIC_POW10_U128_MAX - d])))
    {
      switch (leaf->rel_op)
	{
	case R_EQ:
	  leaf->k_all = EB_ALL_FALSE;
	  break;
	case R_NE:
	  leaf->k_all = EB_ALL_TRUE;
	  break;
	case R_LT:
	case R_LE:
	  leaf->k_all = nv.is_negative ? EB_ALL_FALSE : EB_ALL_TRUE;
	  break;
	default:
	  leaf->k_all = nv.is_negative ? EB_ALL_TRUE : EB_ALL_FALSE;
	  break;
	}
      return NO_ERROR;
    }
  if (d >= 0)
    {
      /* no digit below the column's scale but the ones given up on the way to it (d = 0) */
      assert (!inexact || d == 0);
      q = (nv.coefficient == 0) ? 0 : nv.coefficient * numeric_pow10_u128.value[d];
    }
  else
    {
      if (-d > NUMERIC_POW10_U128_MAX)
	{
	  /* the coefficient has at most 39 digits, all of them below the column's scale */
	  q = 0;
	  r = nv.coefficient;
	}
      else
	{
	  q = nv.coefficient / numeric_pow10_u128.value[-d];
	  r = nv.coefficient % numeric_pow10_u128.value[-d];
	}
      inexact = inexact || r != 0;
    }
  /* the magnitude is below 10^38 here, so it fits a signed int128 */
  kv = nv.is_negative ? -(__int128) q : (__int128) q;
  if (!inexact)
    {
      leaf->k.n = kv;
      return NO_ERROR;
    }
  /* the constant has digits below the column's scale: they decide the operator */
  leaf->k.n = nv.is_negative ? kv - 1 : kv;	/* the magnitude was truncated: floor it */
  switch (leaf->rel_op)
    {
    case R_EQ:
      leaf->k_all = EB_ALL_FALSE;
      break;
    case R_NE:
      leaf->k_all = EB_ALL_TRUE;
      break;
    case R_LT:
    case R_LE:
      leaf->k_op = R_LE;
      break;
    default:
      leaf->k_op = R_GT;
      break;
    }
  return NO_ERROR;
}
int main () { char h[64]; int sc, neg, cs, op; while (scanf ("%34s %d %d %d %d", h, &sc, &neg, &cs, &op) == 5) { DB_VALUE v; v.type = DB_TYPE_NUMERIC; v.scale = sc; v.neg = neg; for (int i = 0; i < 17; i++) { unsigned x; sscanf (h + 2 * i, "%2x", &x); v.buf[i] = x; } EB_LEAF l; memset (&l, 0x5a, sizeof l); l.rel_op = op; int rc = eb_num_leaf_constant (&l, &v, cs); bool n = l.k.n < 0; uint128_t m = n ? -(uint128_t) l.k.n : (uint128_t) l.k.n; printf ("%d %d %d %d %llx %llx\n", rc, l.k_all, l.k_op, n, (unsigned long long) (m >> 64), (unsigned long long) m); } }
