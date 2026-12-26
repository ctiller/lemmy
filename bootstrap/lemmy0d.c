/* Portable ISO C99 seed demand compiler (lemmy0d): compiles lemmyi demand files -> C99. */
#if defined(__unix__) || defined(__APPLE__)
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>
#endif
#include <ctype.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef LEM0D_PART
#define L0D_API
#else
#define L0D_API static
#endif

/* ---- Dynamic string buffer ---- */

typedef struct Buf {
  char *data;
  size_t len;
  size_t cap;
} Buf;

#if !defined(LEM0D_PART) || LEM0D_PART == 1
L0D_API void buf_init(Buf *b) {
  b->data = NULL;
  b->len = 0;
  b->cap = 0;
}

static void buf_reserve(Buf *b, size_t add) {
  if (b->len + add + 1u > b->cap) {
    size_t ncap = b->cap ? b->cap * 2u : 256u;
    char *nd;
    while (ncap < b->len + add + 1u) ncap *= 2u;
    nd = (char *)realloc(b->data, ncap);
    if (!nd) {
      fprintf(stderr, "lemmy0d: out of memory\n");
      exit(2);
    }
    b->data = nd;
    b->cap = ncap;
  }
}

L0D_API void buf_put(Buf *b, const char *s, size_t n) {
  buf_reserve(b, n);
  if (n > 0) memcpy(b->data + b->len, s, n);
  b->len += n;
  b->data[b->len] = '\0';
}

L0D_API void buf_puts(Buf *b, const char *s) {
  buf_put(b, s, strlen(s));
}

L0D_API void buf_printf(Buf *b, const char *fmt, ...) {
  char tmp[1024];
  va_list ap;
  int n;
  va_start(ap, fmt);
  n = vsnprintf(tmp, sizeof(tmp), fmt, ap);
  va_end(ap);
  if (n < 0) return;
  if ((size_t)n < sizeof(tmp)) {
    buf_put(b, tmp, (size_t)n);
  } else {
    char *big = (char *)malloc((size_t)n + 1u);
    if (!big) exit(2);
    va_start(ap, fmt);
    vsnprintf(big, (size_t)n + 1u, fmt, ap);
    va_end(ap);
    buf_put(b, big, (size_t)n);
    free(big);
  }
}

L0D_API char *xstrdup(const char *s) {
  size_t n = strlen(s);
  char *r = (char *)malloc(n + 1u);
  if (!r) exit(2);
  memcpy(r, s, n + 1u);
  return r;
}

L0D_API char *xstrndup(const char *s, size_t n) {
  char *r = (char *)malloc(n + 1u);
  if (!r) exit(2);
  if (n > 0) memcpy(r, s, n);
  r[n] = '\0';
  return r;
}
#else
extern void buf_init(Buf *b);
extern void buf_put(Buf *b, const char *s, size_t n);
extern void buf_puts(Buf *b, const char *s);
extern void buf_printf(Buf *b, const char *fmt, ...);
extern char *xstrdup(const char *s);
extern char *xstrndup(const char *s, size_t n);
#endif

/* ---- Lexer & §2.1 Anchor Stripping / Effective Newline Filter ---- */

typedef enum TokKind {
  TK_EOF = 0,
  TK_IDENT,
  TK_SSA,
  TK_SYM_NAME,
  TK_SYMBOL_LIT,
  TK_INT,
  TK_STR,
  TK_DELIM,
  TK_OP,
  TK_ANCHOR,
  TK_NL
} TokKind;

typedef struct Tok {
  TokKind kind;
  char *text;
  const char *file;
  int line;
  size_t string_length;
} Tok;

typedef struct TokVec {
  Tok *items;
  size_t len;
  size_t cap;
} TokVec;

#if !defined(LEM0D_PART) || LEM0D_PART == 1
static void tv_push(TokVec *v, Tok t) {
  if (v->len == v->cap) {
    size_t nc = v->cap ? v->cap * 2u : 1024u;
    Tok *ni = (Tok *)realloc(v->items, nc * sizeof(Tok));
    if (!ni) exit(2);
    v->items = ni;
    v->cap = nc;
  }
  v->items[v->len++] = t;
}

static int is_ident_start_ch(unsigned char c) {
  return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
}

static int is_ident_cont_ch(unsigned char c) {
  return is_ident_start_ch(c) || (c >= '0' && c <= '9') || c == '\'';
}

static int is_anchor_target_ch(unsigned char c) {
  return is_ident_cont_ch(c) || c == '-' || c == '.' || c == '/' || c == '#' || c == '@';
}

static void lex_error(const char *file, int line, const char *msg) {
  fprintf(stderr, "%s:%d: lex error: %s\n", file, line, msg);
  exit(1);
}

L0D_API void lex_file(const char *path, TokVec *raw) {
  FILE *fp = fopen(path, "rb");
  char *src;
  long fsz;
  size_t i = 0, n;
  int line = 1;
  if (!fp) {
    fprintf(stderr, "lemmy0d: cannot open %s\n", path);
    exit(1);
  }
  fseek(fp, 0, SEEK_END);
  fsz = ftell(fp);
  fseek(fp, 0, SEEK_SET);
  src = (char *)malloc((size_t)fsz + 4u);
  if (!src) exit(2);
  n = fread(src, 1u, (size_t)fsz, fp);
  fclose(fp);
  src[n] = '\0';
  src[n + 1] = '\0';
  src[n + 2] = '\0';
  src[n + 3] = '\0';

  while (i < n) {
    unsigned char c = (unsigned char)src[i];
    Tok tk;
    tk.string_length = 0;
    tk.file = path;
    tk.line = line;

    if (c == ' ' || c == '\t' || c == '\r') {
      i++;
      continue;
    }
    if (c == '\n') {
      tk.kind = TK_NL;
      tk.text = xstrdup("\n");
      tv_push(raw, tk);
      line++;
      i++;
      continue;
    }
    if (c == ';') {
      while (i < n && src[i] != '\n') i++;
      continue;
    }
    /* UTF-8 multi-byte tokens */
    if (c == 0xC2 && ((unsigned char)src[i + 1] == 0xAC || (unsigned char)src[i + 1] == 0xB7)) { /* ¬ · */
      tk.kind = TK_OP;
      tk.text = xstrndup(src + i, 2u);
      tv_push(raw, tk);
      i += 2u;
      continue;
    }
    if (c == 0xC3 && (unsigned char)src[i + 1] == 0x97) { /* × */
      tk.kind = TK_OP;
      tk.text = xstrdup("×");
      tv_push(raw, tk);
      i += 2u;
      continue;
    }
    if ((c == 0xCE && (unsigned char)src[i + 1] >= 0x91 && (unsigned char)src[i + 1] <= 0xBF) ||
        (c == 0xCF && (unsigned char)src[i + 1] >= 0x80 && (unsigned char)src[i + 1] <= 0x89)) {
      size_t st = i;
      i += 2u;
      while (i < n && is_ident_cont_ch((unsigned char)src[i])) i++;
      tk.kind = TK_IDENT;
      tk.text = xstrndup(src + st, i - st);
      tv_push(raw, tk);
      continue;
    }
    if (c == 0xE2) {
      unsigned char c1 = (unsigned char)src[i + 1];
      unsigned char c2 = (unsigned char)src[i + 2];
      if (c1 == 0x9A && c2 == 0x93) { /* ⚓ anchor annotation */
        size_t st = i;
        i += 3u;
        if (i >= n || !is_anchor_target_ch((unsigned char)src[i])) {
          lex_error(path, line, "empty ⚓ anchor target");
        }
        while (i < n && is_anchor_target_ch((unsigned char)src[i])) i++;
        tk.kind = TK_ANCHOR;
        tk.text = xstrndup(src + st, i - st);
        tv_push(raw, tk);
        continue;
      }
      if ((c1 == 0x9F && (c2 == 0xA6 || c2 == 0xA7 || c2 == 0xA8 || c2 == 0xA9)) || /* ⟦ ⟧ ⟨ ⟩ */
          (c1 == 0x8C && (c2 == 0x9C || c2 == 0x9D))) {                             /* ⌜ ⌝ */
        tk.kind = TK_DELIM;
        tk.text = xstrndup(src + i, 3u);
        tv_push(raw, tk);
        i += 3u;
        continue;
      }
      if (c1 == 0x86 && c2 == 0xA6) { /* ↦, ↦ₐ, ↦□ */
        size_t tok_len = 3u;
        if (i + 5u < n && (unsigned char)src[i + 3] == 0xE2 &&
            (((unsigned char)src[i + 4] == 0x82 && (unsigned char)src[i + 5] == 0x90) ||
             ((unsigned char)src[i + 4] == 0x96 && (unsigned char)src[i + 5] == 0xA1))) {
          tok_len = 6u;
        }
        tk.kind = TK_OP;
        tk.text = xstrndup(src + i, tok_len);
        tv_push(raw, tk);
        i += tok_len;
        continue;
      }
      if ((c1 == 0x86 && (c2 == 0x92 || c2 == 0x94)) || /* → ↔ */
          (c1 == 0x87 && c2 == 0x92) ||                 /* ⇒ */
          (c1 == 0x88 && (c2 == 0x80 || c2 == 0x83 || c2 == 0x85 || c2 == 0x88 ||
                          c2 == 0x89 || c2 == 0x97 || c2 == 0xA7 || c2 == 0xA8 ||
                          c2 == 0xA9 || c2 == 0xAA)) || /* ∀ ∃ ∅ ∈ ∉ ∗ ∧ ∨ ∩ ∪ */
          (c1 == 0x89 && (c2 == 0xA0 || c2 == 0xA4 || c2 == 0xA5)) || /* ≠ ≤ ≥ */
          (c1 == 0x8A && (c2 == 0x86 || c2 == 0x91 || c2 == 0x92 || c2 == 0x94 ||
                          c2 == 0xA2 || c2 == 0xA4)) || /* ⊆ ⊑ ⊒ ⊔ ⊢ ⊤ */
          (c1 == 0x96 && c2 == 0xB7)) {                 /* ▷ */
        tk.kind = TK_OP;
        tk.text = xstrndup(src + i, 3u);
        tv_push(raw, tk);
        i += 3u;
        continue;
      }
      if (c1 == 0x9A && c2 == 0xA0) { /* ⚠️ */
        i += 3u;
        if ((unsigned char)src[i] == 0xEF && (unsigned char)src[i + 1] == 0xB8 &&
            (unsigned char)src[i + 2] == 0x8F) {
          i += 3u;
        }
        tk.kind = TK_OP;
        tk.text = xstrdup("⚠️");
        tv_push(raw, tk);
        continue;
      }
    }
    if (c == 0xF0 && (unsigned char)src[i + 1] == 0x9F &&
        (unsigned char)src[i + 2] == 0x8E && (unsigned char)src[i + 3] == 0xB2) { /* 🎲 */
      tk.kind = TK_OP;
      tk.text = xstrdup("🎲");
      tv_push(raw, tk);
      i += 4u;
      continue;
    }

    if (c == '"' && src[i + 1] == '"' && src[i + 2] == '"') {
      Buf sb;
      buf_init(&sb);
      i += 3u;
      if (i < n && src[i] == '\n') {
        i++;
        line++;
      }
      while (i + 2u < n && !(src[i] == '"' && src[i + 1] == '"' && src[i + 2] == '"')) {
        if (src[i] == '\n') line++;
        buf_put(&sb, src + i, 1u);
        i++;
      }
      if (i + 2u >= n) lex_error(path, line, "unterminated triple-quoted string literal");
      i += 3u;
      tk.kind = TK_STR;
      tk.text = sb.data ? sb.data : xstrdup("");
      tk.string_length = sb.len;
      tv_push(raw, tk);
      continue;
    }

    if (c == '"') {
      Buf sb;
      buf_init(&sb);
      i++;
      while (i < n && src[i] != '"') {
        if (src[i] == '\n') lex_error(path, line, "unterminated string literal");
        if (src[i] == '\\') {
          i++;
          if (i >= n) lex_error(path, line, "unterminated escape");
          if (src[i] == 'n') buf_puts(&sb, "\n");
          else if (src[i] == 't') buf_puts(&sb, "\t");
          else if (src[i] == '"') buf_puts(&sb, "\"");
          else if (src[i] == '\\') buf_puts(&sb, "\\");
          else if (src[i] == 'x' && isxdigit((unsigned char)src[i + 1]) &&
                   isxdigit((unsigned char)src[i + 2])) {
            char hx[3];
            unsigned char bv;
            hx[0] = src[i + 1];
            hx[1] = src[i + 2];
            hx[2] = '\0';
            bv = (unsigned char)strtoul(hx, NULL, 16);
            buf_put(&sb, (const char *)&bv, 1u);
            i += 2u;
          } else {
            lex_error(path, line, "invalid string escape");
          }
          i++;
        } else {
          buf_put(&sb, src + i, 1u);
          i++;
        }
      }
      if (i >= n || src[i] != '"') lex_error(path, line, "unterminated string");
      i++;
      tk.kind = TK_STR;
      tk.text = sb.data ? sb.data : xstrdup("");
      tk.string_length = sb.len;
      tv_push(raw, tk);
      continue;
    }

    if (c == '(' || c == ')' || c == '[' || c == ']' || c == '{' || c == '}') {
      tk.kind = TK_DELIM;
      tk.text = xstrndup(src + i, 1u);
      tv_push(raw, tk);
      i++;
      continue;
    }

    if (c == '%' && is_ident_start_ch((unsigned char)src[i + 1])) {
      size_t st = i + 1u;
      i += 2u;
      while (i < n && is_ident_cont_ch((unsigned char)src[i])) i++;
      tk.kind = TK_SSA;
      tk.text = xstrndup(src + st, i - st);
      tv_push(raw, tk);
      continue;
    }

    if (c == '@' && is_ident_start_ch((unsigned char)src[i + 1])) {
      size_t st = i + 1u;
      i += 2u;
      while (i < n) {
        while (i < n && is_ident_cont_ch((unsigned char)src[i])) i++;
        if (src[i] == '.' && is_ident_start_ch((unsigned char)src[i + 1])) {
          i++;
        } else {
          break;
        }
      }
      tk.kind = TK_SYM_NAME;
      tk.text = xstrndup(src + st, i - st);
      tv_push(raw, tk);
      continue;
    }

    if (c == '.' && src[i + 1] == '.') {
      tk.kind = TK_OP;
      tk.text = xstrdup("..");
      tv_push(raw, tk);
      i += 2u;
      continue;
    }

    /* Standalone '.' vs '.ident' symbol literal:
       after an expression-ending token (IDENT, INT, STR, ')', ']', '}', '⟩', SYMBOL_LIT), '.' is projection! */
    if (c == '.' && is_ident_start_ch((unsigned char)src[i + 1])) {
      int prev_is_expr = 0;
      if (raw->len > 0) {
        Tok prev = raw->items[raw->len - 1u];
        if (prev.kind == TK_IDENT || prev.kind == TK_INT || prev.kind == TK_STR ||
            prev.kind == TK_SYMBOL_LIT || prev.kind == TK_SSA || prev.kind == TK_SYM_NAME ||
            (prev.kind == TK_DELIM &&
             (strcmp(prev.text, ")") == 0 || strcmp(prev.text, "]") == 0 ||
              strcmp(prev.text, "}") == 0 || strcmp(prev.text, "⟩") == 0))) {
          prev_is_expr = 1;
        }
      }
      if (!prev_is_expr) {
        size_t st = i + 1u;
        i += 2u;
        while (i < n && is_ident_cont_ch((unsigned char)src[i])) i++;
        tk.kind = TK_SYMBOL_LIT;
        tk.text = xstrndup(src + st, i - st);
        tv_push(raw, tk);
        continue;
      }
    }

    if (c >= '0' && c <= '9') {
      size_t st = i;
      if (c == '0' && (src[i + 1] == 'x' || src[i + 1] == 'X')) {
        i += 2u;
        while (i < n && (isxdigit((unsigned char)src[i]) || src[i] == '_')) i++;
      } else {
        while (i < n && ((src[i] >= '0' && src[i] <= '9') || src[i] == '_')) i++;
      }
      tk.kind = TK_INT;
      tk.text = xstrndup(src + st, i - st);
      tv_push(raw, tk);
      continue;
    }

    if (is_ident_start_ch(c)) {
      size_t st = i;
      i++;
      while (i < n && is_ident_cont_ch((unsigned char)src[i])) i++;
      tk.kind = TK_IDENT;
      tk.text = xstrndup(src + st, i - st);
      tv_push(raw, tk);
      continue;
    }

    /* Multi-char ASCII operators */
    if ((c == ':' && src[i + 1] == '=') || (c == ':' && src[i + 1] == ':') ||
        (c == '+' && src[i + 1] == '+') || (c == '+' && src[i + 1] == '=') ||
        (c == '-' && src[i + 1] == '=') || (c == '*' && src[i + 1] == '=') ||
        (c == '=' && src[i + 1] == '=')) {
      tk.kind = TK_OP;
      tk.text = xstrndup(src + i, 2u);
      tv_push(raw, tk);
      i += 2u;
      continue;
    }

    if (strchr(",=:|+-*/<>._?&^~!#%@", (int)c) != NULL) {
      tk.kind = TK_OP;
      tk.text = xstrndup(src + i, 1u);
      tv_push(raw, tk);
      i++;
      continue;
    }

    {
      char msg[64];
      snprintf(msg, sizeof(msg), "unexpected byte 0x%02X", (unsigned)c);
      lex_error(path, line, msg);
    }
  }
  free(src);
}

static int is_rule2_tok(const Tok *t) {
  static const char *const r2[] = {
    ",", "=", "/", "|", "+", "-", "*", "<", ">", "&", "^",
    ":=", "++", "::", "==", "..", "+=", "-=", "*=",
    "<<", ">>u", ">>s", "<<m", ">>um", ">>sm",
    "<u", "≤u", ">u", "≥u", "<s", "≤s", ">s", "≥s",
    "+f", "-f", "*f", "/f", "==f", "≠f", "<f", "≤f", ">f", "≥f",
    "mod", "rem", "urem", "srem", "then", "else", "with", "in",
    "→", "⇒", "↔", "∧", "∨", "≠", "≤", "≥", "∈", "∉", "∪", "∩", "∗", "==∗", NULL
  };
  int i;
  if (t->kind == TK_DELIM || t->kind == TK_NL || t->kind == TK_ANCHOR) return 0;
  for (i = 0; r2[i]; i++) {
    if (strcmp(t->text, r2[i]) == 0) return 1;
  }
  return 0;
}

static int is_rule3_tok(const Tok *t) {
  static const char *const r3[] = {
    "|", ":", "/", "→", "⇒", "∀", "∃",
    "ghost", "lin", "mask", "unwind", "cleanup", "catch", "requires", "ensures",
    "decreases", "inv", "commits", "give", "take", "refines", "fills", "under",
    "meets", "needs", "where", "by", "handle", "to", "then", "else", "as",
    "sealed", "ends", "start", "on", NULL
  };
  int i;
  if (t->kind == TK_NL || t->kind == TK_ANCHOR) return 0;
  for (i = 0; r3[i]; i++) {
    if (strcmp(t->text, r3[i]) == 0) return 1;
  }
  return 0;
}

L0D_API int is_open_pba_tok(const Tok *t) {
  return t->kind == TK_DELIM &&
         (strcmp(t->text, "(") == 0 || strcmp(t->text, "[") == 0 || strcmp(t->text, "⟨") == 0 ||
          strcmp(t->text, "⌜") == 0 || strcmp(t->text, "⟦") == 0);
}

L0D_API int is_close_pba_tok(const Tok *t) {
  return t->kind == TK_DELIM &&
         (strcmp(t->text, ")") == 0 || strcmp(t->text, "]") == 0 || strcmp(t->text, "⟩") == 0 ||
          strcmp(t->text, "⌝") == 0 || strcmp(t->text, "⟧") == 0);
}

L0D_API void filter_tokens(const TokVec *raw, TokVec *out) {
  TokVec no_anc;
  int dstack[512];
  int dtop = 0;
  size_t i;
  const Tok *prev = NULL;
  memset(&no_anc, 0, sizeof(no_anc));
  for (i = 0; i < raw->len; i++) {
    if (raw->items[i].kind != TK_ANCHOR) {
      tv_push(&no_anc, raw->items[i]);
    }
  }
  {
    size_t next_non_nl = 0u;
    for (i = 0; i < no_anc.len; i++) {
      const Tok *cur = &no_anc.items[i];
      if (cur->kind == TK_NL) {
        int r1 = (dtop > 0 && dstack[dtop - 1] == 1);
        int r2 = (prev == NULL) ? 1 : is_rule2_tok(prev);
        int r3 = 1;
        if (!r1 && !r2) {
          if (next_non_nl <= i) {
            next_non_nl = i + 1u;
            while (next_non_nl < no_anc.len && no_anc.items[next_non_nl].kind == TK_NL) next_non_nl++;
          }
          if (next_non_nl < no_anc.len) {
            r3 = is_rule3_tok(&no_anc.items[next_non_nl]);
          }
        }
        if (r1 || r2 || r3) {
          continue;
        }
        if (out->len == 0 || out->items[out->len - 1u].kind != TK_NL) {
          tv_push(out, *cur);
        }
        prev = NULL;
      } else {
        if (is_open_pba_tok(cur) && dtop < 512) dstack[dtop++] = 1;
        else if (cur->kind == TK_DELIM && strcmp(cur->text, "{") == 0 && dtop < 512) dstack[dtop++] = 2;
        else if (is_close_pba_tok(cur) && dtop > 0 && dstack[dtop - 1] == 1) dtop--;
        else if (cur->kind == TK_DELIM && strcmp(cur->text, "}") == 0 && dtop > 0 && dstack[dtop - 1] == 2) dtop--;
        tv_push(out, *cur);
        prev = cur;
      }
    }
  }
  free(no_anc.items);
}
#else
extern void lex_file(const char *path, TokVec *raw);
extern void filter_tokens(const TokVec *raw, TokVec *out);
extern int is_open_pba_tok(const Tok *t);
extern int is_close_pba_tok(const Tok *t);
#endif

/* ---- AST ---- */

typedef struct StrList {
  char **items;
  size_t len;
  size_t cap;
} StrList;

#if !defined(LEM0D_PART) || LEM0D_PART == 9
L0D_API void sl_push(StrList *l, const char *s) {
  if (l->len == l->cap) {
    size_t nc = l->cap ? l->cap * 2u : 8u;
    char **ni = (char **)realloc(l->items, nc * sizeof(char *));
    if (!ni) exit(2);
    l->items = ni;
    l->cap = nc;
  }
  l->items[l->len++] = xstrdup(s);
}

L0D_API int sl_contains(const StrList *l, const char *s) {
  size_t i;
  for (i = 0; i < l->len; i++) {
    if (strcmp(l->items[i], s) == 0) return 1;
  }
  return 0;
}
#else
extern void sl_push(StrList *l, const char *s);
extern int sl_contains(const StrList *l, const char *s);
#endif

typedef enum PatKind {
  PK_WILD = 0,
  PK_VAR,
  PK_INT,
  PK_BOOL,
  PK_STR,
  PK_SYMLIT,
  PK_TUPLE,
  PK_LIST,
  PK_CONS,
  PK_CTOR
} PatKind;

typedef struct Pat Pat;
struct Pat {
  PatKind kind;
  char *text;
  size_t string_length;
  Pat **subs;
  size_t nsubs;
};

typedef enum ExprKind {
  EK_UNIT = 0,
  EK_BOOL,
  EK_INT,
  EK_STR,
  EK_SYMLIT,
  EK_SYM_VAR,
  EK_VAR,
  EK_TUPLE,
  EK_LIST,
  EK_REC,
  EK_REC_WITH,
  EK_FIELD,
  EK_TUPLE_PROJ,
  EK_INDEX,
  EK_CALL,
  EK_METHOD,
  EK_UNOP,
  EK_BINOP,
  EK_IF,
  EK_MATCH,
  EK_FUN,
  EK_BLOCK
} ExprKind;

typedef struct Expr Expr;
typedef struct Stmt Stmt;

typedef struct MatchArm {
  Pat **pats;
  size_t npats;
  Expr *body;
} MatchArm;

struct Expr {
  ExprKind kind;
  const char *file;
  int line;
  char *op;           /* var name, field name, method name, unop/binop, rec type */
  size_t string_length;
  Expr *a;
  Expr *b;
  Expr *c;
  Expr **args;
  int *arg_mut;
  char **fnames;
  size_t nargs;
  StrList fun_params;
  MatchArm *arms;
  size_t narms;
  Stmt **stmts;
  size_t nstmts;
  size_t proj_idx;
};

typedef enum StmtKind {
  SK_LET = 0,
  SK_VAR,
  SK_ASSIGN,
  SK_IF,
  SK_FOR,
  SK_WITH,
  SK_RETURN,
  SK_EXPR
} StmtKind;

struct Stmt {
  StmtKind kind;
  const char *file;
  int line;
  Pat *let_pat;
  char *var_name;
  StrList lval_fields;
  char *assign_op; /* "=", "+=" */
  Expr *expr;
  Expr *expr2;
  Stmt **body;
  size_t nbody;
  Stmt **else_body;
  size_t nelse;
  char *handler_name;
  char *handler_state_var;
};

/* ---- Symbol tables (Pass 1) ---- */

typedef struct TypeDefInfo {
  char *name;
  StrList fnames;
  StrList ftypes;
} TypeDefInfo;

typedef struct EnumVarInfo {
  char *enum_name;
  char *var_name;
  char *qual_name; /* Enum.Var or none / some */
  size_t arity;
} EnumVarInfo;

typedef struct CapMethodInfo {
  char *cap_name;
  char *method_name;
  size_t arity;
} CapMethodInfo;

typedef struct FnParamInfo {
  char *name;
  char *type_str;
  int is_mut;
} FnParamInfo;

typedef struct DefDecl {
  const char *file;
  int line;
  char *name;
  int is_generic;
  FnParamInfo *params;
  size_t nparams;
  Stmt **body;
  size_t nbody;
} DefDecl;

typedef struct HandlerMethod {
  char *name;
  FnParamInfo *params;
  size_t nparams;
  Stmt **body;
  size_t nbody;
} HandlerMethod;

typedef struct HandlerDecl {
  char *name;      /* e.g. CoreMem.Rc11 */
  char *state_var; /* e.g. st */
  char *cap_name;  /* e.g. CoreMem */
  HandlerMethod *methods;
  size_t nmethods;
} HandlerDecl;

typedef struct DemandFnDecl {
  char *sym_name;    /* e.g. check_program */
  char *target_name; /* e.g. check_program / init_core / step_core */
  FnParamInfo *params;
  size_t nparams;
} DemandFnDecl;

typedef struct DemandPropDecl {
  const char *file;
  int line;
  int is_exists;
  StrList var_names;
  StrList var_types;
  Pat *bound_pat;
  Expr *bound_domain;
  Expr *guard;
  Expr *prop;
} DemandPropDecl;

typedef struct SymHashTab {
  size_t *slots; /* 1-based index into target array */
  size_t cap;
} SymHashTab;

#if !defined(LEM0D_PART) || LEM0D_PART == 9
L0D_API TypeDefInfo *g_types = NULL;
L0D_API size_t g_ntypes = 0;

L0D_API EnumVarInfo *g_evars = NULL;
L0D_API size_t g_nevars = 0;

L0D_API CapMethodInfo *g_cap_methods = NULL;
L0D_API size_t g_ncap_methods = 0;

L0D_API DefDecl *g_defs = NULL;
L0D_API size_t g_ndefs = 0;

L0D_API HandlerDecl *g_handlers = NULL;
L0D_API size_t g_nhandlers = 0;

L0D_API DemandFnDecl *g_demand_fns = NULL;
L0D_API size_t g_ndemand_fns = 0;

L0D_API DemandPropDecl *g_demand_props = NULL;
L0D_API size_t g_ndemand_props = 0;

L0D_API void add_enum_var(const char *ename, const char *vname, const char *qname, size_t arity) {
  g_evars = (EnumVarInfo *)realloc(g_evars, (g_nevars + 1u) * sizeof(EnumVarInfo));
  if (!g_evars) exit(2);
  g_evars[g_nevars].enum_name = xstrdup(ename);
  g_evars[g_nevars].var_name = xstrdup(vname);
  g_evars[g_nevars].qual_name = xstrdup(qname);
  g_evars[g_nevars].arity = arity;
  g_nevars++;
}

/* ---- Hash tables for Pass 2 symbol lookup ---- */

static SymHashTab g_ht_evars = { NULL, 0 };
static SymHashTab g_ht_types = { NULL, 0 };
L0D_API SymHashTab g_ht_defs = { NULL, 0 };
static SymHashTab g_ht_handlers = { NULL, 0 };
static SymHashTab g_ht_demand_fns = { NULL, 0 };

L0D_API uint8_t *g_def_pure = NULL;
L0D_API uint8_t *g_def_memo2 = NULL;
L0D_API uint8_t *g_def_scan_kind = NULL;

L0D_API uint64_t str_hash64(const char *s);
L0D_API const EnumVarInfo *find_enum_var(const char *qname);
L0D_API const CapMethodInfo *find_cap_method(const char *cap, const char *meth);

static int find_def_idx(const char *name) {
  if (!name || !g_ht_defs.slots) return -1;
  {
    size_t pos = (size_t)str_hash64(name) & (g_ht_defs.cap - 1u);
    while (g_ht_defs.slots[pos]) {
      size_t idx = g_ht_defs.slots[pos] - 1u;
      if (strcmp(g_defs[idx].name, name) == 0) return (int)idx;
      pos = (pos + 1u) & (g_ht_defs.cap - 1u);
    }
  }
  return -1;
}

static int is_enum_type_name(const char *tname) {
  size_t i;
  if (!tname || !tname[0]) return 0;
  for (i = 0; i < g_nevars; i++) {
    if (strcmp(g_evars[i].enum_name, tname) == 0) return 1;
  }
  return 0;
}

static int is_pure_builtin_qname(const char *q) {
  static const char *const builtins[] = {
    "some", "String.toBytes", "String.fromBytes", "String.length", "String.slice", "String.byteAt",
    "Symbol.ofString", "Int.ofNat", "Int.natAbs", "List.range",
    "Set.singleton", "Set.ofList", "Set.insert", "Set.union", "Set.intersect",
    "Map.lookup", "Map.contains", "Map.insert", "Map.remove", NULL
  };
  int i;
  for (i = 0; builtins[i]; i++) {
    if (strcmp(q, builtins[i]) == 0) return 1;
  }
  return 0;
}

L0D_API int is_bridge_intrinsic(const char *q) {
  static const char *const bridges[] = {
    "String.withRawBytes", "String.withRawBytes2",
    "String.buildRaw", "String.buildRawFrom",
    "List.withRawI64", "RawBuf.withScratch", "RawBuf.withScratchBuildStr", NULL
  };
  int i;
  if (!q) return 0;
  for (i = 0; bridges[i]; i++) {
    if (strcmp(q, bridges[i]) == 0) return 1;
  }
  return 0;
}

L0D_API char *make_spec_name(const char *sym) {
  size_t n = strlen(sym);
  char *r = (char *)malloc(n + 6u);
  if (!r) exit(2);
  memcpy(r, sym, n);
  memcpy(r + n, "_spec", 6u);
  return r;
}

static void pat_push_names(const Pat *pt, StrList *bound) {
  size_t i;
  if (!pt) return;
  if (pt->kind == PK_VAR && !sl_contains(bound, pt->text)) sl_push(bound, pt->text);
  for (i = 0; i < pt->nsubs; i++) pat_push_names(pt->subs[i], bound);
}

static void sl_truncate(StrList *l, size_t n) {
  while (l->len > n) free(l->items[--l->len]);
}

static int check_expr_purity(const Expr *e, StrList *bound, int allow_local_mut,
                             uint8_t *callee_edges, int use_def_pure);

static int check_stmts_purity(Stmt *const *ss, size_t n, StrList *bound, int allow_local_mut,
                              uint8_t *callee_edges, int use_def_pure) {
  size_t i, saved = bound->len;
  for (i = 0; i < n; i++) {
    const Stmt *s = ss[i];
    if (s->kind == SK_WITH) { sl_truncate(bound, saved); return 0; }
    if (!allow_local_mut && (s->kind == SK_ASSIGN || s->kind == SK_RETURN || s->kind == SK_VAR)) {
      sl_truncate(bound, saved);
      return 0;
    }
    if (!check_expr_purity(s->expr, bound, allow_local_mut, callee_edges, use_def_pure) ||
        !check_expr_purity(s->expr2, bound, allow_local_mut, callee_edges, use_def_pure)) {
      sl_truncate(bound, saved);
      return 0;
    }
    if (s->kind == SK_LET) {
      pat_push_names(s->let_pat, bound);
    } else if (s->kind == SK_VAR) {
      if (!sl_contains(bound, s->var_name)) sl_push(bound, s->var_name);
    } else if (s->kind == SK_FOR) {
      size_t fsave = bound->len;
      if (!sl_contains(bound, s->var_name)) sl_push(bound, s->var_name);
      if (!check_stmts_purity(s->body, s->nbody, bound, allow_local_mut, callee_edges, use_def_pure)) {
        sl_truncate(bound, saved);
        return 0;
      }
      sl_truncate(bound, fsave);
    } else if (s->nbody > 0 || s->nelse > 0) {
      if (!check_stmts_purity(s->body, s->nbody, bound, allow_local_mut, callee_edges, use_def_pure) ||
          !check_stmts_purity(s->else_body, s->nelse, bound, allow_local_mut, callee_edges, use_def_pure)) {
        sl_truncate(bound, saved);
        return 0;
      }
    }
  }
  sl_truncate(bound, saved);
  return 1;
}

static int check_closure_arg_pure(const Expr *fn, StrList *bound, int allow_local_mut,
                                  uint8_t *callee_edges, int use_def_pure) {
  if (!fn) return 0;
  if (fn->kind == EK_FUN) {
    size_t saved = bound->len, i;
    int ok;
    for (i = 0; i < fn->fun_params.len; i++) sl_push(bound, fn->fun_params.items[i]);
    ok = check_expr_purity(fn->a, bound, allow_local_mut, callee_edges, use_def_pure);
    sl_truncate(bound, saved);
    return ok;
  }
  if (fn->kind == EK_FIELD && fn->a && fn->a->kind == EK_VAR &&
      !sl_contains(bound, fn->a->op) &&
      strcmp(fn->a->op, "Symbol") == 0 && strcmp(fn->op, "ofString") == 0) {
    return 1;
  }
  if (fn->kind == EK_VAR && !sl_contains(bound, fn->op)) {
    int di = find_def_idx(fn->op);
    if (di >= 0) {
      if (callee_edges) callee_edges[di] = 1u;
      if (use_def_pure && (!g_def_pure || !g_def_pure[di])) return 0;
      return 1;
    }
  }
  return 0;
}

static int check_expr_purity(const Expr *e, StrList *bound, int allow_local_mut,
                             uint8_t *callee_edges, int use_def_pure) {
  size_t i;
  if (!e) return 1;
  switch (e->kind) {
    case EK_UNIT:
    case EK_BOOL:
    case EK_INT:
    case EK_STR:
    case EK_SYMLIT:
      return 1;
    case EK_SYM_VAR:
      return 0;
    case EK_VAR:
      if (!sl_contains(bound, e->op)) {
        int di = find_def_idx(e->op);
        if (di >= 0) {
          if (callee_edges) callee_edges[di] = 1u;
          if (use_def_pure && (!g_def_pure || !g_def_pure[di])) return 0;
        }
      }
      return 1;
    case EK_TUPLE:
    case EK_LIST:
    case EK_REC:
      for (i = 0; i < e->nargs; i++) {
        if (!check_expr_purity(e->args[i], bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
      }
      return 1;
    case EK_REC_WITH:
      if (!check_expr_purity(e->a, bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
      for (i = 0; i < e->nargs; i++) {
        if (!check_expr_purity(e->args[i], bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
      }
      return 1;
    case EK_FIELD:
    case EK_TUPLE_PROJ:
    case EK_UNOP:
      return check_expr_purity(e->a, bound, allow_local_mut, callee_edges, use_def_pure);
    case EK_INDEX:
    case EK_BINOP:
      return check_expr_purity(e->a, bound, allow_local_mut, callee_edges, use_def_pure) &&
             check_expr_purity(e->b, bound, allow_local_mut, callee_edges, use_def_pure);
    case EK_IF:
      return check_expr_purity(e->a, bound, allow_local_mut, callee_edges, use_def_pure) &&
             check_expr_purity(e->b, bound, allow_local_mut, callee_edges, use_def_pure) &&
             check_expr_purity(e->c, bound, allow_local_mut, callee_edges, use_def_pure);
    case EK_MATCH:
      if (!check_expr_purity(e->a, bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
      for (i = 0; i < e->narms; i++) {
        size_t saved = bound->len, pi;
        for (pi = 0; pi < e->arms[i].npats; pi++) pat_push_names(e->arms[i].pats[pi], bound);
        if (!check_expr_purity(e->arms[i].body, bound, allow_local_mut, callee_edges, use_def_pure)) {
          sl_truncate(bound, saved);
          return 0;
        }
        sl_truncate(bound, saved);
      }
      return 1;
    case EK_FUN: {
      size_t saved = bound->len;
      int ok;
      for (i = 0; i < e->fun_params.len; i++) sl_push(bound, e->fun_params.items[i]);
      ok = check_expr_purity(e->a, bound, allow_local_mut, callee_edges, use_def_pure);
      sl_truncate(bound, saved);
      return ok;
    }
    case EK_BLOCK:
      return check_stmts_purity(e->stmts, e->nstmts, bound, allow_local_mut, callee_edges, use_def_pure);
    case EK_METHOD:
    case EK_CALL: {
      char qbuf[256];
      const char *qname = NULL;
      for (i = 0; i < e->nargs; i++) {
        if (e->arg_mut && e->arg_mut[i]) return 0;
      }
      if (e->kind == EK_CALL && e->a->kind == EK_SYM_VAR) {
        char *sn = make_spec_name(e->a->op);
        int di = find_def_idx(sn);
        free(sn);
        if (di < 0) return 0;
        if (callee_edges) callee_edges[di] = 1u;
        if (use_def_pure && (!g_def_pure || !g_def_pure[di])) return 0;
        for (i = 0; i < e->nargs; i++) {
          if (!check_expr_purity(e->args[i], bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
        }
        return 1;
      }
      if (e->kind == EK_METHOD && e->a->kind == EK_VAR && !sl_contains(bound, e->a->op)) {
        snprintf(qbuf, sizeof(qbuf), "%s.%s", e->a->op, e->op);
        qname = qbuf;
      } else if (e->kind == EK_CALL) {
        if (e->a->kind == EK_VAR && !sl_contains(bound, e->a->op)) {
          qname = e->a->op;
        } else if (e->a->kind == EK_FIELD && e->a->a->kind == EK_VAR && !sl_contains(bound, e->a->a->op)) {
          snprintf(qbuf, sizeof(qbuf), "%s.%s", e->a->a->op, e->a->op);
          qname = qbuf;
        }
      }
      if (qname) {
        if (is_bridge_intrinsic(qname)) {
          int kidx = -1, di;
          char *sn;
          for (i = 0; i < e->nargs; i++) {
            if (e->args[i]->kind == EK_SYM_VAR) { kidx = (int)i; break; }
          }
          if (kidx < 0) return 0;
          sn = make_spec_name(e->args[kidx]->op);
          di = find_def_idx(sn);
          free(sn);
          if (di < 0) return 0;
          if (callee_edges) callee_edges[di] = 1u;
          if (use_def_pure && (!g_def_pure || !g_def_pure[di])) return 0;
          for (i = 0; i < e->nargs; i++) {
            if ((int)i == kidx) continue;
            if (!check_expr_purity(e->args[i], bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
          }
          return 1;
        }
        if (e->kind == EK_METHOD && find_cap_method(e->a->op, e->op)) return 0;
        if (is_pure_builtin_qname(qname) || find_enum_var(qname)) {
          for (i = 0; i < e->nargs; i++) {
            if (!check_expr_purity(e->args[i], bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
          }
          return 1;
        }
        {
          int di = find_def_idx(qname);
          if (di >= 0) {
            if (callee_edges) callee_edges[di] = 1u;
            if (use_def_pure && (!g_def_pure || !g_def_pure[di])) return 0;
            for (i = 0; i < e->nargs; i++) {
              if (!check_expr_purity(e->args[i], bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
            }
            return 1;
          }
        }
        return 0;
      }
      if (e->kind == EK_METHOD) {
        if (!check_expr_purity(e->a, bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
        if (strcmp(e->op, "slice") == 0) {
          for (i = 0; i < e->nargs; i++) {
            if (!check_expr_purity(e->args[i], bound, allow_local_mut, callee_edges, use_def_pure)) return 0;
          }
          return 1;
        }
        if (strcmp(e->op, "map") == 0 || strcmp(e->op, "filter") == 0 ||
            strcmp(e->op, "all") == 0 || strcmp(e->op, "any") == 0) {
          if (e->nargs != 1u) return 0;
          return check_closure_arg_pure(e->args[0], bound, allow_local_mut, callee_edges, use_def_pure);
        }
        if (strcmp(e->op, "foldl") == 0) {
          if (e->nargs != 2u) return 0;
          return check_closure_arg_pure(e->args[0], bound, allow_local_mut, callee_edges, use_def_pure) &&
                 check_expr_purity(e->args[1], bound, allow_local_mut, callee_edges, use_def_pure);
        }
        return 0;
      }
      return 0;
    }
  }
  return 0;
}

L0D_API int expr_is_pure(const Expr *e) {
  StrList bound;
  int ok;
  memset(&bound, 0, sizeof(bound));
  ok = check_expr_purity(e, &bound, 0, NULL, 1);
  sl_truncate(&bound, 0u);
  free(bound.items);
  return ok;
}

static int expr_is_var_name(const Expr *e, const char *nm) {
  return e && e->kind == EK_VAR && strcmp(e->op, nm) == 0;
}

static int expr_is_len_of(const Expr *e, const char *xs) {
  return e && e->kind == EK_FIELD && strcmp(e->op, "length") == 0 && expr_is_var_name(e->a, xs);
}

static int expr_uses_only_elem(const Expr *e, const char *xs, const char *iv,
                               const char *forb1, const char *forb2) {
  size_t i;
  if (!e) return 1;
  if (e->kind == EK_INDEX) {
    if (expr_is_var_name(e->a, xs) && expr_is_var_name(e->b, iv)) return 1;
    return expr_uses_only_elem(e->a, xs, iv, forb1, forb2) &&
           expr_uses_only_elem(e->b, xs, iv, forb1, forb2);
  }
  if (e->kind == EK_VAR) {
    if (strcmp(e->op, xs) == 0 || strcmp(e->op, iv) == 0) return 0;
    if (forb1 && strcmp(e->op, forb1) == 0) return 0;
    if (forb2 && strcmp(e->op, forb2) == 0) return 0;
    return 1;
  }
  if (e->kind == EK_FUN || e->kind == EK_BLOCK || e->kind == EK_MATCH) return 0;
  if (!expr_uses_only_elem(e->a, xs, iv, forb1, forb2) ||
      !expr_uses_only_elem(e->b, xs, iv, forb1, forb2) ||
      !expr_uses_only_elem(e->c, xs, iv, forb1, forb2)) return 0;
  for (i = 0; i < e->nargs; i++) {
    if (!expr_uses_only_elem(e->args[i], xs, iv, forb1, forb2)) return 0;
  }
  return 1;
}

static uint8_t classify_scan_def(const DefDecl *dd) {
  const char *xs, *idx;
  if (dd->nparams != 2u || dd->params[0].is_mut || dd->params[1].is_mut) return 0u;
  if (!dd->params[0].type_str || strncmp(dd->params[0].type_str, "List[", 5) != 0) return 0u;
  if (!dd->params[1].type_str || strcmp(dd->params[1].type_str, "Nat") != 0) return 0u;
  xs = dd->params[0].name;
  idx = dd->params[1].name;

  /* Pattern 1: forward-find returning Option[Nat]
     var k = idx; for _ in idx .. xs.length { if k < xs.length && pred(xs[k]) { return some(k) }; k += 1 }; return none */
  if (dd->nbody == 3u && dd->body[0]->kind == SK_VAR &&
      expr_is_var_name(dd->body[0]->expr, idx) &&
      dd->body[1]->kind == SK_FOR &&
      dd->body[1]->expr->kind == EK_BINOP && strcmp(dd->body[1]->expr->op, "..") == 0 &&
      expr_is_var_name(dd->body[1]->expr->a, idx) &&
      expr_is_len_of(dd->body[1]->expr->b, xs) &&
      dd->body[1]->nbody == 2u &&
      dd->body[2]->kind == SK_RETURN && expr_is_var_name(dd->body[2]->expr, "none")) {
    const char *kv = dd->body[0]->var_name;
    const char *fv = dd->body[1]->var_name;
    const Stmt *s_if = dd->body[1]->body[0];
    const Stmt *s_inc = dd->body[1]->body[1];
    if (s_if->kind == SK_EXPR && s_if->expr->kind == EK_IF &&
        s_if->expr->c && s_if->expr->c->kind == EK_UNIT &&
        s_if->expr->a->kind == EK_BINOP && strcmp(s_if->expr->a->op, "∧") == 0 &&
        s_if->expr->a->a->kind == EK_BINOP && strcmp(s_if->expr->a->a->op, "<") == 0 &&
        expr_is_var_name(s_if->expr->a->a->a, kv) &&
        expr_is_len_of(s_if->expr->a->a->b, xs) &&
        s_if->expr->b->kind == EK_BLOCK && s_if->expr->b->nstmts == 1u &&
        s_if->expr->b->stmts[0]->kind == SK_RETURN &&
        s_if->expr->b->stmts[0]->expr->kind == EK_CALL &&
        expr_is_var_name(s_if->expr->b->stmts[0]->expr->a, "some") &&
        s_if->expr->b->stmts[0]->expr->nargs == 1u &&
        expr_is_var_name(s_if->expr->b->stmts[0]->expr->args[0], kv) &&
        s_inc->kind == SK_ASSIGN && strcmp(s_inc->var_name, kv) == 0 &&
        s_inc->lval_fields.len == 0u &&
        ((strcmp(s_inc->assign_op, "+=") == 0 && s_inc->expr->kind == EK_INT && strcmp(s_inc->expr->op, "1") == 0) ||
         (strcmp(s_inc->assign_op, "=") == 0 && s_inc->expr->kind == EK_BINOP &&
          strcmp(s_inc->expr->op, "+") == 0 && expr_is_var_name(s_inc->expr->a, kv) &&
          s_inc->expr->b->kind == EK_INT && strcmp(s_inc->expr->b->op, "1") == 0)) &&
        expr_uses_only_elem(s_if->expr->a->b, xs, kv, idx, fv) &&
        expr_is_pure(s_if->expr->a->b)) {
      return 1u;
    }
  }

  /* Pattern 2: tail-recursive forward-skip returning Nat
     if pos < xs.length && pred(xs[pos]) then self(xs, pos + 1) else pos */
  if (dd->nbody == 1u && dd->body[0]->kind == SK_EXPR && dd->body[0]->expr->kind == EK_IF) {
    const Expr *e = dd->body[0]->expr;
    if (e->a->kind == EK_BINOP && strcmp(e->a->op, "∧") == 0 &&
        e->a->a->kind == EK_BINOP && strcmp(e->a->a->op, "<") == 0 &&
        expr_is_var_name(e->a->a->a, idx) && expr_is_len_of(e->a->a->b, xs) &&
        e->b && e->b->kind == EK_CALL && expr_is_var_name(e->b->a, dd->name) &&
        e->b->nargs == 2u && expr_is_var_name(e->b->args[0], xs) &&
        e->b->args[1]->kind == EK_BINOP && strcmp(e->b->args[1]->op, "+") == 0 &&
        expr_is_var_name(e->b->args[1]->a, idx) &&
        e->b->args[1]->b->kind == EK_INT && strcmp(e->b->args[1]->b->op, "1") == 0 &&
        expr_is_var_name(e->c, idx) &&
        expr_uses_only_elem(e->a->b, xs, idx, NULL, NULL) &&
        expr_is_pure(e->a->b)) {
      return 2u;
    }
  }

  return 0u;
}

static void analyze_defs(void) {
  size_t i, j, n = g_ndefs;
  uint8_t *edges;
  uint8_t *rec;
  free(g_def_pure);
  free(g_def_memo2);
  free(g_def_scan_kind);
  g_def_pure = NULL;
  g_def_memo2 = NULL;
  g_def_scan_kind = NULL;
  if (n == 0u) return;

  g_def_pure = (uint8_t *)calloc(n, 1u);
  g_def_memo2 = (uint8_t *)calloc(n, 1u);
  g_def_scan_kind = (uint8_t *)calloc(n, 1u);
  edges = (uint8_t *)calloc(n * n, 1u);
  rec = (uint8_t *)calloc(n, 1u);
  if (!g_def_pure || !g_def_memo2 || !g_def_scan_kind || !edges || !rec) exit(2);

  /* Pass 1: local purity + direct call graph */
  for (i = 0; i < n; i++) {
    const DefDecl *dd = &g_defs[i];
    int has_mut = 0;
    StrList bound;
    memset(&bound, 0, sizeof(bound));
    for (j = 0; j < dd->nparams; j++) {
      if (dd->params[j].is_mut) has_mut = 1;
      sl_push(&bound, dd->params[j].name);
    }
    if (!has_mut && check_stmts_purity(dd->body, dd->nbody, &bound, 1, &edges[i * n], 0)) {
      g_def_pure[i] = 1u;
    }
    sl_truncate(&bound, 0u);
    free(bound.items);
  }

  /* Pass 2: transitive purity fixed point */
  {
    int changed = 1;
    while (changed) {
      changed = 0;
      for (i = 0; i < n; i++) {
        if (!g_def_pure[i]) continue;
        for (j = 0; j < n; j++) {
          if (edges[i * n + j] && !g_def_pure[j]) {
            g_def_pure[i] = 0u;
            changed = 1;
            break;
          }
        }
      }
    }
  }

  /* Pass 3: detect self- and mutual-recursion cycles via BFS per def */
  {
    uint8_t *vis = (uint8_t *)malloc(n);
    size_t *q = (size_t *)malloc(n * sizeof(size_t));
    if (!vis || !q) exit(2);
    for (i = 0; i < n; i++) {
      size_t qh = 0u, qt = 0u;
      memset(vis, 0, n);
      for (j = 0; j < n; j++) {
        if (edges[i * n + j]) {
          if (j == i) { rec[i] = 1u; break; }
          vis[j] = 1u;
          q[qt++] = j;
        }
      }
      while (!rec[i] && qh < qt) {
        size_t u = q[qh++];
        for (j = 0; j < n; j++) {
          if (edges[u * n + j]) {
            if (j == i) { rec[i] = 1u; break; }
            if (!vis[j]) { vis[j] = 1u; q[qt++] = j; }
          }
        }
      }
    }
    free(vis);
    free(q);
  }

  /* Pass 4: classify memoizable pure recursive 2-arg enum defs & forward-scan defs */
  for (i = 0; i < n; i++) {
    const DefDecl *dd = &g_defs[i];
    if (!g_def_pure[i]) continue;
    g_def_scan_kind[i] = classify_scan_def(dd);
    if (g_def_scan_kind[i] == 0u && rec[i] && dd->nparams == 2u &&
        !dd->params[0].is_mut && !dd->params[1].is_mut &&
        is_enum_type_name(dd->params[1].type_str)) {
      g_def_memo2[i] = 1u;
    }
  }

  free(edges);
  free(rec);
}

L0D_API uint64_t str_hash64(const char *s) {
  uint64_t h = UINT64_C(14695981039346656037);
  while (*s) {
    h ^= (unsigned char)*s++;
    h *= UINT64_C(1099511628211);
  }
  return h;
}

static void ht_init(SymHashTab *ht, size_t count) {
  size_t cap = 64u;
  while (cap < count * 2u + 8u) cap *= 2u;
  free(ht->slots);
  ht->slots = (size_t *)calloc(cap, sizeof(size_t));
  if (!ht->slots) exit(2);
  ht->cap = cap;
}

L0D_API void build_sym_indices(void) {
  size_t i;
  ht_init(&g_ht_evars, g_nevars);
  for (i = 0; i < g_nevars; i++) {
    size_t pos = (size_t)str_hash64(g_evars[i].qual_name) & (g_ht_evars.cap - 1u);
    while (g_ht_evars.slots[pos]) pos = (pos + 1u) & (g_ht_evars.cap - 1u);
    g_ht_evars.slots[pos] = i + 1u;
  }
  ht_init(&g_ht_types, g_ntypes);
  for (i = 0; i < g_ntypes; i++) {
    size_t pos = (size_t)str_hash64(g_types[i].name) & (g_ht_types.cap - 1u);
    while (g_ht_types.slots[pos]) pos = (pos + 1u) & (g_ht_types.cap - 1u);
    g_ht_types.slots[pos] = i + 1u;
  }
  ht_init(&g_ht_defs, g_ndefs);
  for (i = 0; i < g_ndefs; i++) {
    size_t pos = (size_t)str_hash64(g_defs[i].name) & (g_ht_defs.cap - 1u);
    while (g_ht_defs.slots[pos]) pos = (pos + 1u) & (g_ht_defs.cap - 1u);
    g_ht_defs.slots[pos] = i + 1u;
  }
  ht_init(&g_ht_handlers, g_nhandlers);
  for (i = 0; i < g_nhandlers; i++) {
    size_t pos = (size_t)str_hash64(g_handlers[i].name) & (g_ht_handlers.cap - 1u);
    while (g_ht_handlers.slots[pos]) pos = (pos + 1u) & (g_ht_handlers.cap - 1u);
    g_ht_handlers.slots[pos] = i + 1u;
  }
  ht_init(&g_ht_demand_fns, g_ndemand_fns);
  for (i = 0; i < g_ndemand_fns; i++) {
    size_t pos = (size_t)str_hash64(g_demand_fns[i].sym_name) & (g_ht_demand_fns.cap - 1u);
    while (g_ht_demand_fns.slots[pos]) pos = (pos + 1u) & (g_ht_demand_fns.cap - 1u);
    g_ht_demand_fns.slots[pos] = i + 1u;
  }
  analyze_defs();
}

L0D_API const EnumVarInfo *find_enum_var(const char *qname) {
  size_t i;
  if (g_ht_evars.slots) {
    size_t pos = (size_t)str_hash64(qname) & (g_ht_evars.cap - 1u);
    while (g_ht_evars.slots[pos]) {
      const EnumVarInfo *e = &g_evars[g_ht_evars.slots[pos] - 1u];
      if (strcmp(e->qual_name, qname) == 0) return e;
      pos = (pos + 1u) & (g_ht_evars.cap - 1u);
    }
    return NULL;
  }
  for (i = 0; i < g_nevars; i++) {
    if (strcmp(g_evars[i].qual_name, qname) == 0) return &g_evars[i];
  }
  return NULL;
}

L0D_API const TypeDefInfo *find_type_def(const char *name) {
  size_t i;
  if (g_ht_types.slots) {
    size_t pos = (size_t)str_hash64(name) & (g_ht_types.cap - 1u);
    while (g_ht_types.slots[pos]) {
      const TypeDefInfo *t = &g_types[g_ht_types.slots[pos] - 1u];
      if (strcmp(t->name, name) == 0) return t;
      pos = (pos + 1u) & (g_ht_types.cap - 1u);
    }
    return NULL;
  }
  for (i = 0; i < g_ntypes; i++) {
    if (strcmp(g_types[i].name, name) == 0) return &g_types[i];
  }
  return NULL;
}

L0D_API const CapMethodInfo *find_cap_method(const char *cap, const char *meth) {
  size_t i;
  for (i = 0; i < g_ncap_methods; i++) {
    if (strcmp(g_cap_methods[i].cap_name, cap) == 0 &&
        strcmp(g_cap_methods[i].method_name, meth) == 0) {
      return &g_cap_methods[i];
    }
  }
  return NULL;
}

L0D_API const DefDecl *find_def(const char *name) {
  size_t i;
  if (g_ht_defs.slots) {
    size_t pos = (size_t)str_hash64(name) & (g_ht_defs.cap - 1u);
    while (g_ht_defs.slots[pos]) {
      const DefDecl *d = &g_defs[g_ht_defs.slots[pos] - 1u];
      if (strcmp(d->name, name) == 0) return d;
      pos = (pos + 1u) & (g_ht_defs.cap - 1u);
    }
    return NULL;
  }
  for (i = 0; i < g_ndefs; i++) {
    if (strcmp(g_defs[i].name, name) == 0) return &g_defs[i];
  }
  return NULL;
}

L0D_API const HandlerDecl *find_handler(const char *name) {
  size_t i;
  if (g_ht_handlers.slots) {
    size_t pos = (size_t)str_hash64(name) & (g_ht_handlers.cap - 1u);
    while (g_ht_handlers.slots[pos]) {
      const HandlerDecl *h = &g_handlers[g_ht_handlers.slots[pos] - 1u];
      if (strcmp(h->name, name) == 0) return h;
      pos = (pos + 1u) & (g_ht_handlers.cap - 1u);
    }
    return NULL;
  }
  for (i = 0; i < g_nhandlers; i++) {
    if (strcmp(g_handlers[i].name, name) == 0) return &g_handlers[i];
  }
  return NULL;
}

L0D_API const DemandFnDecl *find_demand_fn(const char *name) {
  size_t i;
  if (g_ht_demand_fns.slots) {
    size_t pos = (size_t)str_hash64(name) & (g_ht_demand_fns.cap - 1u);
    while (g_ht_demand_fns.slots[pos]) {
      const DemandFnDecl *d = &g_demand_fns[g_ht_demand_fns.slots[pos] - 1u];
      if (strcmp(d->sym_name, name) == 0) return d;
      pos = (pos + 1u) & (g_ht_demand_fns.cap - 1u);
    }
    return NULL;
  }
  for (i = 0; i < g_ndemand_fns; i++) {
    if (strcmp(g_demand_fns[i].sym_name, name) == 0) return &g_demand_fns[i];
  }
  return NULL;
}

/* ---- Pre-interned symbol collector for generated C99 ---- */

L0D_API char **g_gsyms = NULL;
L0D_API size_t g_ngsyms = 0;
static size_t g_gsyms_cap = 0;
static size_t *g_gsyms_ht = NULL;
static size_t g_gsyms_ht_cap = 0;

static void gsym_rehash(void) {
  size_t nc = g_gsyms_ht_cap ? g_gsyms_ht_cap * 2u : 256u;
  size_t *nt = (size_t *)calloc(nc, sizeof(size_t));
  size_t i;
  if (!nt) exit(2);
  for (i = 0; i < g_ngsyms; i++) {
    size_t pos = (size_t)str_hash64(g_gsyms[i]) & (nc - 1u);
    while (nt[pos]) pos = (pos + 1u) & (nc - 1u);
    nt[pos] = i + 1u;
  }
  free(g_gsyms_ht);
  g_gsyms_ht = nt;
  g_gsyms_ht_cap = nc;
}

static size_t gsym_intern(const char *s) {
  size_t pos;
  if (!g_gsyms_ht_cap) gsym_rehash();
  pos = (size_t)str_hash64(s) & (g_gsyms_ht_cap - 1u);
  while (g_gsyms_ht[pos]) {
    size_t id = g_gsyms_ht[pos] - 1u;
    if (strcmp(g_gsyms[id], s) == 0) return id;
    pos = (pos + 1u) & (g_gsyms_ht_cap - 1u);
  }
  if (g_ngsyms * 2u >= g_gsyms_ht_cap) {
    gsym_rehash();
    pos = (size_t)str_hash64(s) & (g_gsyms_ht_cap - 1u);
    while (g_gsyms_ht[pos]) pos = (pos + 1u) & (g_gsyms_ht_cap - 1u);
  }
  if (g_ngsyms == g_gsyms_cap) {
    size_t nc = g_gsyms_cap ? g_gsyms_cap * 2u : 128u;
    g_gsyms = (char **)realloc(g_gsyms, nc * sizeof(char *));
    if (!g_gsyms) exit(2);
    g_gsyms_cap = nc;
  }
  g_gsyms[g_ngsyms] = xstrdup(s);
  g_gsyms_ht[pos] = g_ngsyms + 1u;
  return g_ngsyms++;
}

L0D_API void emit_gsym(Buf *b, const char *s) {
  buf_printf(b, "lem_gsym[%luu]", (unsigned long)gsym_intern(s));
}

L0D_API int try_parse_u64_lit(const char *s, uint64_t *out) {
  uint64_t base = 10u, acc = 0u;
  int saw_digit = 0;
  if (!s || !s[0] || s[0] == '-') return 0;
  if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
    base = 16u;
    s += 2;
  }
  while (*s) {
    unsigned char c = (unsigned char)*s++;
    uint64_t d;
    if (c == '_') continue;
    if (c >= '0' && c <= '9') d = (uint64_t)(c - '0');
    else if (base == 16u && c >= 'a' && c <= 'f') d = (uint64_t)(10 + (c - 'a'));
    else if (base == 16u && c >= 'A' && c <= 'F') d = (uint64_t)(10 + (c - 'A'));
    else return 0;
    if (acc > (UINT64_MAX - d) / base) return 0;
    acc = acc * base + d;
    saw_digit = 1;
  }
  if (!saw_digit) return 0;
  *out = acc;
  return 1;
}
#else
extern TypeDefInfo *g_types;
extern size_t g_ntypes;
extern EnumVarInfo *g_evars;
extern size_t g_nevars;
extern CapMethodInfo *g_cap_methods;
extern size_t g_ncap_methods;
extern DefDecl *g_defs;
extern size_t g_ndefs;
extern HandlerDecl *g_handlers;
extern size_t g_nhandlers;
extern DemandFnDecl *g_demand_fns;
extern size_t g_ndemand_fns;
extern DemandPropDecl *g_demand_props;
extern size_t g_ndemand_props;
extern SymHashTab g_ht_defs;
extern uint8_t *g_def_pure;
extern uint8_t *g_def_memo2;
extern uint8_t *g_def_scan_kind;
extern char **g_gsyms;
extern size_t g_ngsyms;
extern void add_enum_var(const char *ename, const char *vname, const char *qname, size_t arity);
extern uint64_t str_hash64(const char *s);
extern void build_sym_indices(void);
extern int expr_is_pure(const Expr *e);
extern int is_bridge_intrinsic(const char *q);
extern char *make_spec_name(const char *sym);
extern const EnumVarInfo *find_enum_var(const char *qname);
extern const TypeDefInfo *find_type_def(const char *name);
extern const CapMethodInfo *find_cap_method(const char *cap, const char *meth);
extern const DefDecl *find_def(const char *name);
extern const HandlerDecl *find_handler(const char *name);
extern const DemandFnDecl *find_demand_fn(const char *name);
extern void emit_gsym(Buf *b, const char *s);
extern int try_parse_u64_lit(const char *s, uint64_t *out);
#endif

/* ---- Parser ---- */

typedef struct Parser {
  const Tok *toks;
  size_t len;
  size_t pos;
} Parser;

#if !defined(LEM0D_PART) || LEM0D_PART == 2
static Tok p_eof_tok = { TK_EOF, "", "<eof>", 0, 0 };

L0D_API const Tok *p_peek(const Parser *p, size_t off) {
  if (p->pos + off >= p->len) return &p_eof_tok;
  return &p->toks[p->pos + off];
}

L0D_API const Tok *p_cur(const Parser *p) {
  return p_peek(p, 0u);
}

L0D_API void p_skip_nls(Parser *p) {
  while (p->pos < p->len && p->toks[p->pos].kind == TK_NL) {
    p->pos++;
  }
}

L0D_API void p_err(const Parser *p, const char *msg) {
  const Tok *t = p_cur(p);
  fprintf(stderr, "%s:%d: parse error near '%s': %s\n", t->file, t->line, t->text, msg);
  exit(1);
}

L0D_API int p_is(const Parser *p, const char *s) {
  const Tok *t = p_cur(p);
  return t->kind != TK_EOF && t->kind != TK_STR && t->kind != TK_SYMBOL_LIT &&
         t->kind != TK_SSA && t->kind != TK_SYM_NAME && strcmp(t->text, s) == 0;
}

L0D_API int p_eat(Parser *p, const char *s) {
  if (p_is(p, s)) {
    p->pos++;
    return 1;
  }
  return 0;
}

L0D_API void p_expect(Parser *p, const char *s) {
  if (!p_eat(p, s)) {
    char msg[128];
    snprintf(msg, sizeof(msg), "expected '%s'", s);
    p_err(p, msg);
  }
}

L0D_API char *p_ident(Parser *p) {
  const Tok *t = p_cur(p);
  if (t->kind != TK_IDENT) p_err(p, "expected identifier");
  p->pos++;
  return xstrdup(t->text);
}

L0D_API char *p_path(Parser *p) {
  Buf b;
  buf_init(&b);
  buf_puts(&b, p_ident(p));
  while (p_is(p, ".") && p_peek(p, 1u)->kind == TK_IDENT) {
    p->pos++;
    buf_puts(&b, ".");
    buf_puts(&b, p_cur(p)->text);
    p->pos++;
  }
  return b.data;
}

/* Parse a type expression into a normalized type string (e.g. "Nat", "List[Nat]", "Map[Symbol, CoreType]") */
L0D_API char *parse_type_str(Parser *p) {
  Buf b;
  int depth = 0;
  buf_init(&b);
  if (p_is(p, "(") || p_is(p, "[") || p_is(p, "{") || p_is(p, "⟨")) {
    const Tok *t0 = p_cur(p);
    buf_puts(&b, t0->text);
    depth = 1;
    p->pos++;
    while (p->pos < p->len && depth > 0) {
      const Tok *t = p_cur(p);
      if (t->kind == TK_NL) {
        p->pos++;
        continue;
      }
      if (is_open_pba_tok(t) || (t->kind == TK_DELIM && strcmp(t->text, "{") == 0)) depth++;
      else if (is_close_pba_tok(t) || (t->kind == TK_DELIM && strcmp(t->text, "}") == 0)) depth--;
      buf_puts(&b, t->text);
      p->pos++;
    }
  } else {
    char *base = p_path(p);
    buf_puts(&b, base);
    free(base);
    if (p_is(p, "[")) {
      buf_puts(&b, "[");
      p->pos++;
      depth = 1;
      while (p->pos < p->len && depth > 0) {
        const Tok *t = p_cur(p);
        if (t->kind == TK_NL) {
          p->pos++;
          continue;
        }
        if (t->kind == TK_DELIM && strcmp(t->text, "[") == 0) depth++;
        else if (t->kind == TK_DELIM && strcmp(t->text, "]") == 0) depth--;
        if (strcmp(t->text, ",") == 0) buf_puts(&b, ", ");
        else buf_puts(&b, t->text);
        p->pos++;
      }
    }
  }
  /* Retain product/arrow spelling without assigning grouping here. The seed
     erases lambda annotations; demand domains receive the normalized string. */
  if (p_is(p, "×") || p_is(p, "→")) {
    int product = p_eat(p, "×");
    if (!product) p_expect(p, "→");
    char *rhs = parse_type_str(p);
    buf_puts(&b, product ? "×" : " → ");
    buf_puts(&b, rhs);
    free(rhs);
  }
  if (p_eat(p, "@align")) {
    p_expect(p, "(");
    p->pos++;
    p_expect(p, ")");
  }
  return b.data ? b.data : xstrdup("Unit");
}

static int paren_followed_by_arrow(const Parser *p) {
  int d = 1;
  size_t k = p->pos + 1u;
  while (k < p->len && d > 0) {
    if (p->toks[k].kind == TK_DELIM && strcmp(p->toks[k].text, "(") == 0) d++;
    else if (p->toks[k].kind == TK_DELIM && strcmp(p->toks[k].text, ")") == 0) d--;
    k++;
  }
  while (k < p->len && p->toks[k].kind == TK_NL) k++;
  return (k < p->len && strcmp(p->toks[k].text, "→") == 0);
}

L0D_API void skip_static_params(Parser *p) {
  while (1) {
    if (p_eat(p, "static")) {
      while (p_is(p, "(") && !paren_followed_by_arrow(p)) {
        int d = 1;
        p->pos++;
        while (p->pos < p->len && d > 0) {
          if (p_is(p, "(")) d++;
          else if (p_is(p, ")")) d--;
          p->pos++;
        }
      }
    } else if (p_is(p, "[")) {
      int d = 1;
      p->pos++;
      while (p->pos < p->len && d > 0) {
        if (p_is(p, "[")) d++;
        else if (p_is(p, "]")) d--;
        p->pos++;
      }
    } else {
      break;
    }
  }
}

L0D_API void parse_param_list(Parser *p, FnParamInfo **out_ps, size_t *out_n) {
  FnParamInfo *ps = NULL;
  size_t n = 0;
  p_skip_nls(p);
  while (!p_is(p, ")") && p_cur(p)->kind != TK_EOF) {
    FnParamInfo pi;
    p_skip_nls(p);
    pi.is_mut = 0;
    if (p_eat(p, "mut")) pi.is_mut = 1;
    else (void)p_eat(p, "consume");
    if (p_cur(p)->kind == TK_SSA) {
      pi.name = xstrdup(p_cur(p)->text);
      p->pos++;
    } else {
      pi.name = p_ident(p);
    }
    p_expect(p, ":");
    pi.type_str = parse_type_str(p);
    if (p_eat(p, "as")) {
      free(parse_type_str(p));
    }
    ps = (FnParamInfo *)realloc(ps, (n + 1u) * sizeof(FnParamInfo));
    ps[n++] = pi;
    p_skip_nls(p);
    if (!p_eat(p, ",")) break;
    p_skip_nls(p);
  }
  *out_ps = ps;
  *out_n = n;
}

L0D_API Expr *new_expr(ExprKind k, const Parser *p) {
  Expr *e = (Expr *)calloc(1u, sizeof(Expr));
  if (!e) exit(2);
  e->kind = k;
  e->file = p_cur(p)->file;
  e->line = p_cur(p)->line;
  return e;
}

L0D_API Stmt *new_stmt(StmtKind k, const Parser *p) {
  Stmt *s = (Stmt *)calloc(1u, sizeof(Stmt));
  if (!s) exit(2);
  s->kind = k;
  s->file = p_cur(p)->file;
  s->line = p_cur(p)->line;
  return s;
}

L0D_API Pat *parse_pat(Parser *p);

static Pat *parse_pat_atom(Parser *p) {
  Pat *pt = (Pat *)calloc(1u, sizeof(Pat));
  const Tok *t = p_cur(p);
  if (!pt) exit(2);

  if (p_eat(p, "_")) {
    pt->kind = PK_WILD;
    return pt;
  }
  if (p_eat(p, "true")) {
    pt->kind = PK_BOOL;
    pt->text = xstrdup("1");
    return pt;
  }
  if (p_eat(p, "false")) {
    pt->kind = PK_BOOL;
    pt->text = xstrdup("0");
    return pt;
  }
  if (t->kind == TK_INT) {
    pt->kind = PK_INT;
    pt->text = xstrdup(t->text);
    p->pos++;
    return pt;
  }
  if (t->kind == TK_STR) {
    pt->kind = PK_STR;
    pt->text = xstrndup(t->text, t->string_length);
    pt->string_length = t->string_length;
    p->pos++;
    return pt;
  }
  if (t->kind == TK_SYMBOL_LIT) {
    pt->kind = PK_SYMLIT;
    pt->text = xstrdup(t->text);
    p->pos++;
    return pt;
  }
  if (p_eat(p, "(")) {
    Pat **subs = NULL;
    size_t ns = 0;
    p_skip_nls(p);
    while (!p_is(p, ")") && p_cur(p)->kind != TK_EOF) {
      Pat *sp;
      p_skip_nls(p);
      sp = parse_pat_atom(p);
      if (p_eat(p, "::")) {
        Pat *rhs = parse_pat_atom(p);
        Pat *cp = (Pat *)calloc(1u, sizeof(Pat));
        cp->kind = PK_CONS;
        cp->subs = (Pat **)malloc(2u * sizeof(Pat *));
        cp->subs[0] = sp;
        cp->subs[1] = rhs;
        cp->nsubs = 2u;
        sp = cp;
      }
      subs = (Pat **)realloc(subs, (ns + 1u) * sizeof(Pat *));
      subs[ns++] = sp;
      p_skip_nls(p);
      if (!p_eat(p, ",")) break;
    }
    p_expect(p, ")");
    if (ns == 1u) {
      free(pt);
      return subs[0];
    }
    pt->kind = PK_TUPLE;
    pt->subs = subs;
    pt->nsubs = ns;
    return pt;
  }
  if (p_eat(p, "[")) {
    Pat **subs = NULL;
    size_t ns = 0;
    p_skip_nls(p);
    while (!p_is(p, "]") && p_cur(p)->kind != TK_EOF) {
      subs = (Pat **)realloc(subs, (ns + 1u) * sizeof(Pat *));
      subs[ns++] = parse_pat_atom(p);
      if (!p_eat(p, ",")) break;
    }
    p_expect(p, "]");
    pt->kind = PK_LIST;
    pt->subs = subs;
    pt->nsubs = ns;
    return pt;
  }
  if (t->kind == TK_IDENT) {
    char *path = p_path(p);
    if (p_eat(p, "(")) {
      Pat **subs = NULL;
      size_t ns = 0;
      p_skip_nls(p);
      while (!p_is(p, ")") && p_cur(p)->kind != TK_EOF) {
        Pat *sp = parse_pat_atom(p);
        if (p_eat(p, "::")) {
          Pat *rhs = parse_pat_atom(p);
          Pat *cp = (Pat *)calloc(1u, sizeof(Pat));
          cp->kind = PK_CONS;
          cp->subs = (Pat **)malloc(2u * sizeof(Pat *));
          cp->subs[0] = sp;
          cp->subs[1] = rhs;
          cp->nsubs = 2u;
          sp = cp;
        }
        subs = (Pat **)realloc(subs, (ns + 1u) * sizeof(Pat *));
        subs[ns++] = sp;
        if (!p_eat(p, ",")) break;
      }
      p_expect(p, ")");
      pt->kind = PK_CTOR;
      pt->text = path;
      pt->subs = subs;
      pt->nsubs = ns;
      return pt;
    }
    if (strchr(path, '.') != NULL || strcmp(path, "none") == 0) {
      pt->kind = PK_CTOR;
      pt->text = path;
      return pt;
    }
    pt->kind = PK_VAR;
    pt->text = path;
    return pt;
  }
  p_err(p, "expected pattern");
  return pt;
}

L0D_API Pat *parse_pat(Parser *p) {
  Pat *lhs = parse_pat_atom(p);
  if (p_eat(p, "::")) {
    Pat *rhs = parse_pat(p);
    Pat *cp = (Pat *)calloc(1u, sizeof(Pat));
    cp->kind = PK_CONS;
    cp->subs = (Pat **)malloc(2u * sizeof(Pat *));
    cp->subs[0] = lhs;
    cp->subs[1] = rhs;
    cp->nsubs = 2u;
    return cp;
  }
  return lhs;
}
#else
extern const Tok *p_peek(const Parser *p, size_t off);
extern const Tok *p_cur(const Parser *p);
extern void p_skip_nls(Parser *p);
extern void p_err(const Parser *p, const char *msg);
extern int p_is(const Parser *p, const char *s);
extern int p_eat(Parser *p, const char *s);
extern void p_expect(Parser *p, const char *s);
extern char *p_ident(Parser *p);
extern char *p_path(Parser *p);
extern char *parse_type_str(Parser *p);
extern void skip_static_params(Parser *p);
extern void parse_param_list(Parser *p, FnParamInfo **out_ps, size_t *out_n);
extern Expr *new_expr(ExprKind k, const Parser *p);
extern Stmt *new_stmt(StmtKind k, const Parser *p);
extern Pat *parse_pat(Parser *p);
#endif /* !LEM0D_PART || LEM0D_PART == 2 */

#if !defined(LEM0D_PART) || LEM0D_PART == 7
L0D_API Expr *parse_expr(Parser *p);
#ifdef LEM0D_PART
extern Stmt *parse_stmt(Parser *p);
extern void parse_block_stmts(Parser *p, Stmt ***out_s, size_t *out_n);
#else
static Stmt *parse_stmt(Parser *p);
static void parse_block_stmts(Parser *p, Stmt ***out_s, size_t *out_n);
#endif

static Expr *parse_let_seq_expr(Parser *p) {
  p_skip_nls(p);
  if (p_is(p, "let")) {
    Stmt **stmts = NULL;
    size_t nstmts = 0;
    Expr *blk;
    while (p_is(p, "let")) {
      Stmt *s = new_stmt(SK_LET, p);
      p->pos++;
      s->let_pat = parse_pat(p);
      if (p_eat(p, ":")) free(parse_type_str(p));
      p_expect(p, "=");
      p_skip_nls(p);
      s->expr = parse_expr(p);
      stmts = (Stmt **)realloc(stmts, (nstmts + 1u) * sizeof(Stmt *));
      stmts[nstmts++] = s;
      p_skip_nls(p);
    }
    {
      Stmt *s = new_stmt(SK_EXPR, p);
      s->expr = parse_let_seq_expr(p);
      stmts = (Stmt **)realloc(stmts, (nstmts + 1u) * sizeof(Stmt *));
      stmts[nstmts++] = s;
    }
    blk = new_expr(EK_BLOCK, p);
    blk->stmts = stmts;
    blk->nstmts = nstmts;
    return blk;
  }
  return parse_expr(p);
}

/* Check if '{' after an identifier path is a record literal `Path { f := v }` or `{}` vs an `if`/`match` block `{ ... }`:
   a record literal has `{ }` or `{ ident := ... }`. */
static int looks_like_record_lit(const Parser *p) {
  size_t k = 0;
  if (!p_is(p, "{")) return 0;
  k = 1u;
  while (p_peek(p, k)->kind == TK_NL) k++;
  if (strcmp(p_peek(p, k)->text, "}") == 0) return 1;
  if (p_peek(p, k)->kind == TK_IDENT) {
    size_t k2 = k + 1u;
    while (p_peek(p, k2)->kind == TK_NL) k2++;
    if (strcmp(p_peek(p, k2)->text, ":=") == 0) return 1;
  }
  return 0;
}

static Expr *parse_atom(Parser *p) {
  const Tok *t = p_cur(p);

  if (p_eat(p, "true")) {
    Expr *e = new_expr(EK_BOOL, p);
    e->op = xstrdup("1");
    return e;
  }
  if (p_eat(p, "false")) {
    Expr *e = new_expr(EK_BOOL, p);
    e->op = xstrdup("0");
    return e;
  }
  if (t->kind == TK_INT) {
    Expr *e = new_expr(EK_INT, p);
    e->op = xstrdup(t->text);
    p->pos++;
    return e;
  }
  if (t->kind == TK_STR) {
    Expr *e = new_expr(EK_STR, p);
    e->op = xstrndup(t->text, t->string_length);
    e->string_length = t->string_length;
    p->pos++;
    return e;
  }
  if (t->kind == TK_SYMBOL_LIT) {
    Expr *e = new_expr(EK_SYMLIT, p);
    e->op = xstrdup(t->text);
    p->pos++;
    return e;
  }
  if (p_is(p, "if")) {
    Expr *e = new_expr(EK_IF, p);
    p->pos++;
    e->a = parse_expr(p);
    p_skip_nls(p);
    if (p_eat(p, "then")) {
      e->b = parse_let_seq_expr(p);
      p_skip_nls(p);
      p_expect(p, "else");
      e->c = parse_let_seq_expr(p);
    } else if (p_is(p, "{")) {
      Expr *tb = new_expr(EK_BLOCK, p);
      parse_block_stmts(p, &tb->stmts, &tb->nstmts);
      e->b = tb;
      p_skip_nls(p);
      if (p_eat(p, "else")) {
        p_skip_nls(p);
        if (p_is(p, "{")) {
          Expr *eb = new_expr(EK_BLOCK, p);
          parse_block_stmts(p, &eb->stmts, &eb->nstmts);
          e->c = eb;
        } else {
          e->c = parse_atom(p);
        }
      } else {
        e->c = new_expr(EK_UNIT, p);
      }
    } else {
      p_err(p, "expected 'then' or '{' after 'if'");
    }
    return e;
  }
  if (p_is(p, "match")) {
    Expr *e = new_expr(EK_MATCH, p);
    p->pos++;
    e->a = parse_expr(p);
    p_skip_nls(p);
    p_expect(p, "{");
    p_skip_nls(p);
    while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
      MatchArm arm;
      memset(&arm, 0, sizeof(arm));
      while (1) {
        p_skip_nls(p);
        arm.pats = (Pat **)realloc(arm.pats, (arm.npats + 1u) * sizeof(Pat *));
        arm.pats[arm.npats++] = parse_pat(p);
        if (!p_eat(p, "|")) break;
      }
      p_expect(p, "⇒");
      p_skip_nls(p);
      if (p_is(p, "{") && !looks_like_record_lit(p)) {
        /* Check if '{ e with ... }': if token after '{' + expr is 'with', parse_expr handles it! */
        size_t save_pos = p->pos;
        int is_with_upd = 0;
        {
          /* Quick scan to matching '}': if top-level 'with' appears before ':=', it's record update! */
          int d = 1;
          size_t k = save_pos + 1u;
          while (k < p->len && d > 0) {
            const Tok *tk = &p->toks[k];
            if (tk->kind == TK_DELIM && (strcmp(tk->text, "{") == 0 || strcmp(tk->text, "(") == 0 || strcmp(tk->text, "[") == 0)) d++;
            else if (tk->kind == TK_DELIM && (strcmp(tk->text, "}") == 0 || strcmp(tk->text, ")") == 0 || strcmp(tk->text, "]") == 0)) d--;
            else if (d == 1 && strcmp(tk->text, "with") == 0) {
              /* verify next non-nl ident is followed by ':=' */
              size_t k2 = k + 1u;
              while (k2 < p->len && p->toks[k2].kind == TK_NL) k2++;
              if (k2 + 1u < p->len && p->toks[k2].kind == TK_IDENT && strcmp(p->toks[k2 + 1u].text, ":=") == 0) {
                is_with_upd = 1;
              }
              break;
            }
            k++;
          }
        }
        if (is_with_upd) {
          arm.body = parse_expr(p);
        } else {
          Expr *blk = new_expr(EK_BLOCK, p);
          parse_block_stmts(p, &blk->stmts, &blk->nstmts);
          arm.body = blk;
        }
      } else {
        /* In a match arm `pat ⇒ let x = ...\n body`, multiple statements until next pattern `pat ⇒` or `}`!
           Wait: look at layout.demand / mem.demand / ops.demand! Many match arms write:
           `some(x) ⇒\n  let y = ...\n  y + 1` WITHOUT `{ }`!! */
        Stmt **stmts = NULL;
        size_t nstmts = 0;
        while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
          /* Does the current line start a new match arm `<pat> [| <pat>]* ⇒`? */
          if (nstmts > 0) {
            int d = 0;
            size_t k = p->pos;
            int found_arrow = 0;
            while (k < p->len) {
              const Tok *tk = &p->toks[k];
              if (d == 0 && (tk->kind == TK_NL || (tk->kind == TK_DELIM && strcmp(tk->text, "}") == 0))) break;
              if (tk->kind == TK_DELIM && (strcmp(tk->text, "(") == 0 || strcmp(tk->text, "[") == 0 || strcmp(tk->text, "{") == 0)) d++;
              else if (tk->kind == TK_DELIM && (strcmp(tk->text, ")") == 0 || strcmp(tk->text, "]") == 0 || strcmp(tk->text, "}") == 0)) d--;
              else if (d == 0 && strcmp(tk->text, "⇒") == 0) {
                found_arrow = 1;
                break;
              }
              k++;
            }
            if (found_arrow) break;
          }
          {
            Stmt *s = parse_stmt(p);
            stmts = (Stmt **)realloc(stmts, (nstmts + 1u) * sizeof(Stmt *));
            stmts[nstmts++] = s;
            if (p_eat(p, ",")) break;
          }
          p_skip_nls(p);
        }
        if (nstmts == 1u && stmts[0]->kind == SK_EXPR) {
          arm.body = stmts[0]->expr;
          free(stmts[0]);
          free(stmts);
        } else {
          Expr *blk = new_expr(EK_BLOCK, p);
          blk->stmts = stmts;
          blk->nstmts = nstmts;
          arm.body = blk;
        }
      }
      e->arms = (MatchArm *)realloc(e->arms, (e->narms + 1u) * sizeof(MatchArm));
      e->arms[e->narms++] = arm;
      p_skip_nls(p);
      (void)p_eat(p, ",");
      p_skip_nls(p);
    }
    p_expect(p, "}");
    return e;
  }
  if (p_is(p, "fun")) {
    Expr *e = new_expr(EK_FUN, p);
    p->pos++;
    p_expect(p, "(");
    while (!p_is(p, ")") && p_cur(p)->kind != TK_EOF) {
      char *pn = p_ident(p);
      sl_push(&e->fun_params, pn);
      free(pn);
      if (p_eat(p, ":")) free(parse_type_str(p));
      if (!p_eat(p, ",")) break;
    }
    p_expect(p, ")");
    p_expect(p, "⇒");
    p_skip_nls(p);
    /* Fun body may also have `let` lines inside `foldl(fun (...) ⇒\n let x = ...\n expr, init)`! */
    if (p_is(p, "{") && !looks_like_record_lit(p)) {
      Expr *blk = new_expr(EK_BLOCK, p);
      parse_block_stmts(p, &blk->stmts, &blk->nstmts);
      e->a = blk;
    } else {
      e->a = parse_let_seq_expr(p);
    }
    return e;
  }
  if (p_is(p, "(")) {
    Expr *first;
    p->pos++;
    p_skip_nls(p);
    if (p_eat(p, ")")) {
      return new_expr(EK_UNIT, p);
    }
    first = parse_let_seq_expr(p);
    p_skip_nls(p);
    if (p_eat(p, ":")) {
      /* Type ascription `(expr : Type)` */
      free(parse_type_str(p));
      p_skip_nls(p);
      p_expect(p, ")");
      return first;
    }
    if (p_eat(p, ",")) {
      Expr *tup = new_expr(EK_TUPLE, p);
      tup->args = (Expr **)malloc(2u * sizeof(Expr *));
      tup->args[0] = first;
      tup->nargs = 1u;
      while (!p_is(p, ")") && p_cur(p)->kind != TK_EOF) {
        p_skip_nls(p);
        tup->args = (Expr **)realloc(tup->args, (tup->nargs + 1u) * sizeof(Expr *));
        tup->args[tup->nargs++] = parse_expr(p);
        p_skip_nls(p);
        if (!p_eat(p, ",")) break;
      }
      p_expect(p, ")");
      return tup;
    }
    p_expect(p, ")");
    return first;
  }
  if (p_is(p, "[")) {
    Expr *lst = new_expr(EK_LIST, p);
    p->pos++;
    p_skip_nls(p);
    while (!p_is(p, "]") && p_cur(p)->kind != TK_EOF) {
      p_skip_nls(p);
      lst->args = (Expr **)realloc(lst->args, (lst->nargs + 1u) * sizeof(Expr *));
      lst->args[lst->nargs++] = parse_expr(p);
      p_skip_nls(p);
      if (!p_eat(p, ",")) break;
      p_skip_nls(p);
    }
    p_expect(p, "]");
    return lst;
  }
  if (p_is(p, "{")) {
    /* Functional record update `{ base with f := v, ... }` or expression block `{ let ... }` */
    size_t save_p = p->pos;
    int is_upd = 0;
    {
      int d = 1;
      size_t k = save_p + 1u;
      while (k < p->len && d > 0) {
        const Tok *tk = &p->toks[k];
        if (tk->kind == TK_DELIM && (strcmp(tk->text, "{") == 0 || strcmp(tk->text, "(") == 0 || strcmp(tk->text, "[") == 0)) d++;
        else if (tk->kind == TK_DELIM && (strcmp(tk->text, "}") == 0 || strcmp(tk->text, ")") == 0 || strcmp(tk->text, "]") == 0)) d--;
        else if (d == 1 && strcmp(tk->text, "with") == 0) {
          is_upd = 1;
          break;
        }
        k++;
      }
    }
    if (is_upd) {
      Expr *e = new_expr(EK_REC_WITH, p);
      p->pos++;
      p_skip_nls(p);
      e->a = parse_expr(p);
      p_skip_nls(p);
      p_expect(p, "with");
      p_skip_nls(p);
      while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
        char *fn;
        Expr *fv;
        p_skip_nls(p);
        fn = p_ident(p);
        p_expect(p, ":=");
        p_skip_nls(p);
        fv = parse_expr(p);
        e->fnames = (char **)realloc(e->fnames, (e->nargs + 1u) * sizeof(char *));
        e->args = (Expr **)realloc(e->args, (e->nargs + 1u) * sizeof(Expr *));
        e->fnames[e->nargs] = fn;
        e->args[e->nargs] = fv;
        e->nargs++;
        p_skip_nls(p);
        if (!p_eat(p, ",")) break;
        p_skip_nls(p);
      }
      p_expect(p, "}");
      return e;
    } else {
      Expr *blk = new_expr(EK_BLOCK, p);
      parse_block_stmts(p, &blk->stmts, &blk->nstmts);
      return blk;
    }
  }
  if (p_is(p, "∀") || p_is(p, "∃")) {
    p->pos++;
    while (!p_is(p, ",") && p_cur(p)->kind != TK_EOF) {
      if (p_is(p, "(")) {
        int d = 1;
        p->pos++;
        while (p->pos < p->len && d > 0) {
          if (p_is(p, "(")) d++;
          else if (p_is(p, ")")) d--;
          p->pos++;
        }
      } else {
        p->pos++;
      }
    }
    p_expect(p, ",");
    p_skip_nls(p);
    return parse_expr(p);
  }
  if (t->kind == TK_SYM_NAME) {
    Expr *e = new_expr(EK_SYM_VAR, p);
    e->op = xstrdup(t->text);
    p->pos++;
    return e;
  }
  if (t->kind == TK_IDENT) {
    Expr *e = new_expr(EK_VAR, p);
    e->op = p_ident(p);
    if (looks_like_record_lit(p)) {
      e->kind = EK_REC;
      p_expect(p, "{");
      p_skip_nls(p);
      while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
        char *fn;
        Expr *fv;
        p_skip_nls(p);
        fn = p_ident(p);
        p_expect(p, ":=");
        p_skip_nls(p);
        fv = parse_expr(p);
        e->fnames = (char **)realloc(e->fnames, (e->nargs + 1u) * sizeof(char *));
        e->args = (Expr **)realloc(e->args, (e->nargs + 1u) * sizeof(Expr *));
        e->fnames[e->nargs] = fn;
        e->args[e->nargs] = fv;
        e->nargs++;
        p_skip_nls(p);
        if (!p_eat(p, ",")) break;
        p_skip_nls(p);
      }
      p_expect(p, "}");
    }
    return e;
  }
  p_err(p, "expected expression");
  return NULL;
}

static void skip_bracket_type_args(Parser *p) {
  int d = 1;
  p_expect(p, "[");
  while (p->pos < p->len && d > 0) {
    if (p_is(p, "[")) d++;
    else if (p_is(p, "]")) d--;
    p->pos++;
  }
}

/* Heuristic: `[` is erased static type arguments (e.g. `all_distinct[Symbol]`, `Map.empty[K, V]`, `Set.empty[T]`, `map_opt_list[A, B]`)
   when the base is `Map.empty`, `Set.empty`, `all_distinct`, or `map_opt_list`! */
static int is_type_arg_base(const Expr *base) {
  if (base->kind == EK_VAR &&
      (strcmp(base->op, "all_distinct") == 0 || strcmp(base->op, "map_opt_list") == 0)) {
    return 1;
  }
  if (base->kind == EK_FIELD && base->a->kind == EK_VAR &&
      ((strcmp(base->a->op, "Map") == 0 && strcmp(base->op, "empty") == 0) ||
       (strcmp(base->a->op, "Set") == 0 && strcmp(base->op, "empty") == 0))) {
    return 1;
  }
  return 0;
}

static Expr *parse_postfix(Parser *p) {
  Expr *e = parse_atom(p);
  while (p_cur(p)->kind != TK_NL && p_cur(p)->kind != TK_EOF) {
    if (p_eat(p, ".")) {
      const Tok *nt = p_cur(p);
      if (nt->kind == TK_INT) {
        Expr *pe = new_expr(EK_TUPLE_PROJ, p);
        pe->a = e;
        pe->proj_idx = (size_t)strtoul(nt->text, NULL, 10);
        p->pos++;
        e = pe;
      } else if (nt->kind == TK_IDENT) {
        char *fname = p_ident(p);
        /* Check if followed immediately by `[TypeArgs]` on Map.empty / Set.empty */
        Expr *fe = new_expr(EK_FIELD, p);
        fe->a = e;
        fe->op = fname;
        if (p_is(p, "[") && is_type_arg_base(fe)) {
          skip_bracket_type_args(p);
        }
        if (p_is(p, "(")) {
          Expr *mc = new_expr(EK_METHOD, p);
          mc->a = e;
          mc->op = xstrdup(fname);
          p->pos++;
          p_skip_nls(p);
          while (!p_is(p, ")") && p_cur(p)->kind != TK_EOF) {
            int is_m = 0;
            p_skip_nls(p);
            if (p_eat(p, "mut")) is_m = 1;
            mc->args = (Expr **)realloc(mc->args, (mc->nargs + 1u) * sizeof(Expr *));
            mc->arg_mut = (int *)realloc(mc->arg_mut, (mc->nargs + 1u) * sizeof(int));
            mc->arg_mut[mc->nargs] = is_m;
            mc->args[mc->nargs] = parse_expr(p);
            mc->nargs++;
            p_skip_nls(p);
            if (!p_eat(p, ",")) break;
            p_skip_nls(p);
          }
          p_expect(p, ")");
          free(fe->op);
          free(fe);
          e = mc;
        } else {
          e = fe;
        }
      } else {
        p_err(p, "expected field/method name or tuple index after '.'");
      }
    } else if (p_is(p, "[") && p->pos > 0 && p_cur(p)->line == p->toks[p->pos - 1u].line) {
      if (is_type_arg_base(e)) {
        skip_bracket_type_args(p);
      } else {
        Expr *ie = new_expr(EK_INDEX, p);
        p->pos++;
        p_skip_nls(p);
        ie->a = e;
        ie->b = parse_expr(p);
        p_skip_nls(p);
        p_expect(p, "]");
        e = ie;
      }
    } else if (p_is(p, "(") && p->pos > 0 && p_cur(p)->line == p->toks[p->pos - 1u].line) {
      Expr *ce = new_expr(EK_CALL, p);
      ce->a = e;
      p->pos++;
      p_skip_nls(p);
      while (!p_is(p, ")") && p_cur(p)->kind != TK_EOF) {
        int is_m = 0;
        p_skip_nls(p);
        if (p_eat(p, "mut")) is_m = 1;
        ce->args = (Expr **)realloc(ce->args, (ce->nargs + 1u) * sizeof(Expr *));
        ce->arg_mut = (int *)realloc(ce->arg_mut, (ce->nargs + 1u) * sizeof(int));
        ce->arg_mut[ce->nargs] = is_m;
        ce->args[ce->nargs] = parse_expr(p);
        ce->nargs++;
        p_skip_nls(p);
        if (!p_eat(p, ",")) break;
        p_skip_nls(p);
      }
      p_expect(p, ")");
      e = ce;
    } else {
      break;
    }
  }
  return e;
}

static Expr *parse_prefix(Parser *p) {
  if (p_eat(p, "¬")) {
    Expr *e = new_expr(EK_UNOP, p);
    e->op = xstrdup("¬");
    e->a = parse_prefix(p);
    return e;
  }
  if (p_eat(p, "-")) {
    Expr *e = new_expr(EK_UNOP, p);
    e->op = xstrdup("-");
    e->a = parse_prefix(p);
    return e;
  }
  return parse_postfix(p);
}

static Expr *parse_mul(Parser *p) {
  Expr *e = parse_prefix(p);
  while (p_is(p, "*") || p_is(p, "/") || p_is(p, "mod")) {
    /* Careful: `/` at top of demand/def header is capability row `/ { ... }`, NOT division!
       If token after `/` is `{`, stop! */
    if (p_is(p, "/") && strcmp(p_peek(p, 1u)->text, "{") == 0) break;
    {
      Expr *b = new_expr(EK_BINOP, p);
      b->op = xstrdup(p_cur(p)->text);
      p->pos++;
      p_skip_nls(p);
      b->a = e;
      b->b = parse_prefix(p);
      e = b;
    }
  }
  return e;
}

static Expr *parse_add(Parser *p) {
  Expr *e = parse_mul(p);
  while (p_is(p, "+") || p_is(p, "-")) {
    Expr *b = new_expr(EK_BINOP, p);
    b->op = xstrdup(p_cur(p)->text);
    p->pos++;
    p_skip_nls(p);
    b->a = e;
    b->b = parse_mul(p);
    e = b;
  }
  return e;
}

static Expr *parse_list_ops(Parser *p) {
  Expr *e = parse_add(p);
  if (p_eat(p, "::")) {
    Expr *b = new_expr(EK_BINOP, p);
    p_skip_nls(p);
    b->op = xstrdup("::");
    b->a = e;
    b->b = parse_list_ops(p); /* right-associative */
    return b;
  }
  while (p_eat(p, "++")) {
    Expr *b = new_expr(EK_BINOP, p);
    p_skip_nls(p);
    b->op = xstrdup("++");
    b->a = e;
    b->b = parse_add(p);
    e = b;
  }
  if (p_eat(p, "..")) {
    Expr *b = new_expr(EK_BINOP, p);
    p_skip_nls(p);
    b->op = xstrdup("..");
    b->a = e;
    b->b = parse_add(p);
    e = b;
  }
  return e;
}

static Expr *parse_cmp(Parser *p) {
  Expr *e = parse_list_ops(p);
  while (p_is(p, "==") || p_is(p, "≠") || p_is(p, "<") ||
         p_is(p, "≤") || p_is(p, ">") || p_is(p, "≥") || p_is(p, "∈")) {
    Expr *b = new_expr(EK_BINOP, p);
    b->op = xstrdup(p_cur(p)->text);
    p->pos++;
    p_skip_nls(p);
    b->a = e;
    b->b = parse_list_ops(p);
    e = b;
  }
  return e;
}

static Expr *parse_and(Parser *p) {
  Expr *e = parse_cmp(p);
  while (p_eat(p, "∧")) {
    Expr *b = new_expr(EK_BINOP, p);
    p_skip_nls(p);
    b->op = xstrdup("∧");
    b->a = e;
    b->b = parse_cmp(p);
    e = b;
  }
  return e;
}

static Expr *parse_or(Parser *p) {
  Expr *e = parse_and(p);
  while (p_eat(p, "∨")) {
    Expr *b = new_expr(EK_BINOP, p);
    p_skip_nls(p);
    b->op = xstrdup("∨");
    b->a = e;
    b->b = parse_and(p);
    e = b;
  }
  return e;
}

static Expr *parse_imp(Parser *p) {
  Expr *e = parse_or(p);
  if (p_eat(p, "→") || p_eat(p, "↔")) {
    const char *op = p->toks[p->pos - 1u].text;
    Expr *b = new_expr(EK_BINOP, p);
    p_skip_nls(p);
    b->op = xstrdup(op);
    b->a = e;
    b->b = parse_imp(p);
    return b;
  }
  return e;
}

L0D_API Expr *parse_expr(Parser *p) {
  return parse_imp(p);
}
#else
extern Expr *parse_expr(Parser *p);
#endif /* !LEM0D_PART || LEM0D_PART == 7 */

#if !defined(LEM0D_PART) || LEM0D_PART == 5
L0D_API void parse_block_stmts(Parser *p, Stmt ***out_s, size_t *out_n);
L0D_API Stmt *parse_stmt(Parser *p) {
  p_skip_nls(p);
  if (p_is(p, "let")) {
    Stmt *s = new_stmt(SK_LET, p);
    p->pos++;
    s->let_pat = parse_pat(p);
    if (p_eat(p, ":")) free(parse_type_str(p));
    p_expect(p, "=");
    p_skip_nls(p);
    s->expr = parse_expr(p);
    return s;
  }
  if (p_is(p, "var")) {
    Stmt *s = new_stmt(SK_VAR, p);
    p->pos++;
    s->var_name = p_ident(p);
    if (p_eat(p, ":")) free(parse_type_str(p));
    p_expect(p, "=");
    p_skip_nls(p);
    s->expr = parse_expr(p);
    return s;
  }
  if (p_is(p, "return")) {
    Stmt *s = new_stmt(SK_RETURN, p);
    p->pos++;
    if (p_cur(p)->kind != TK_NL && !p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
      s->expr = parse_expr(p);
    } else {
      s->expr = new_expr(EK_UNIT, p);
    }
    return s;
  }
  if (p_is(p, "for")) {
    Stmt *s = new_stmt(SK_FOR, p);
    p->pos++;
    s->var_name = p_ident(p);
    p_expect(p, "in");
    s->expr = parse_expr(p);
    p_skip_nls(p);
    parse_block_stmts(p, &s->body, &s->nbody);
    return s;
  }
  if (p_is(p, "with")) {
    Stmt *s = new_stmt(SK_WITH, p);
    p->pos++;
    if (p_cur(p)->kind != TK_SYM_NAME) p_err(p, "expected @HandlerName after 'with'");
    s->handler_name = xstrdup(p_cur(p)->text);
    p->pos++;
    p_expect(p, "(");
    p_expect(p, "mut");
    s->handler_state_var = p_ident(p);
    p_expect(p, ")");
    p_skip_nls(p);
    parse_block_stmts(p, &s->body, &s->nbody);
    return s;
  }
  /* Statement-level `if cond { ... } [else ...]` vs expression `if cond then ... else ...` */
  if (p_is(p, "if")) {
    size_t save_p = p->pos;
    Expr *cond;
    p->pos++;
    cond = parse_expr(p);
    p_skip_nls(p);
    if (p_is(p, "{")) {
      /* Wait: if this `if ... { ... } else { ... }` is the LAST value expression of a block,
         parsing it as EK_IF works for BOTH statement and value positions! Let's check:
         an `if c { ... }` WITHOUT `else` has Unit value when used as statement!
         EK_IF already handles `if c { ... } [else ...]` AND returns Unit if no `else`! */
      p->pos = save_p;
    } else {
      p->pos = save_p;
    }
    (void)cond;
  }
  /* Check for MVS assignment `ident (.ident)* ("=" | "+=") expr` */
  if (p_cur(p)->kind == TK_IDENT) {
    size_t k = 1u;
    while (strcmp(p_peek(p, k)->text, ".") == 0 && p_peek(p, k + 1u)->kind == TK_IDENT) {
      k += 2u;
    }
    if (strcmp(p_peek(p, k)->text, "=") == 0 || strcmp(p_peek(p, k)->text, "+=") == 0) {
      Stmt *s = new_stmt(SK_ASSIGN, p);
      s->var_name = p_ident(p);
      while (p_eat(p, ".")) {
        char *fn = p_ident(p);
        sl_push(&s->lval_fields, fn);
        free(fn);
      }
      s->assign_op = xstrdup(p_cur(p)->text);
      p->pos++;
      p_skip_nls(p);
      s->expr = parse_expr(p);
      return s;
    }
  }
  {
    Stmt *s = new_stmt(SK_EXPR, p);
    s->expr = parse_expr(p);
    return s;
  }
}

L0D_API void parse_block_stmts(Parser *p, Stmt ***out_s, size_t *out_n) {
  Stmt **ss = NULL;
  size_t n = 0;
  p_expect(p, "{");
  p_skip_nls(p);
  while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
    Stmt *s = parse_stmt(p);
    ss = (Stmt **)realloc(ss, (n + 1u) * sizeof(Stmt *));
    ss[n++] = s;
    p_skip_nls(p);
  }
  p_expect(p, "}");
  *out_s = ss;
  *out_n = n;
}

/* Data fields/variants admit comma/newline runs between members and one
   optional trailing comma before trailing newlines. Preserve the seed's
   existing treatment of an absent separator; do not broaden trailing runs. */
static void p_data_separators(Parser *p, int record) {
  size_t commas = 0;
  int first_comma = p_is(p, ",");
  while (p_is(p, ",") || p_cur(p)->kind == TK_NL) {
    if (p_eat(p, ",")) commas++;
    else p->pos++;
  }
  if (commas && (p_is(p, "}") || (record && p_is(p, "where"))) &&
      (commas != 1u || !first_comma))
    p_err(p, "expected data member after separator");
}

static void skip_balanced_group(Parser *p, const char *open_s, const char *close_s) {
  int d = 1;
  p->pos++;
  while (p->pos < p->len && d > 0) {
    if (p_is(p, open_s)) d++;
    else if (p_is(p, close_s)) d--;
    p->pos++;
  }
}

static int is_decl_cont_tok(const Tok *t) {
  static const char *const kws[] = {
    "static", "ghost", "lin", "mask", "unwind", "cleanup", "catch", "requires", "ensures",
    "decreases", "inv", "commits", "give", "take", "refines", "fills", "under", "with",
    "meets", "needs", "where", "by", "→", "/", "{", "(", "[", "⟨", NULL
  };
  int i;
  if (t->kind == TK_EOF || t->kind == TK_STR || t->kind == TK_SYMBOL_LIT ||
      t->kind == TK_SSA || t->kind == TK_SYM_NAME) return 0;
  for (i = 0; kws[i]; i++) {
    if (strcmp(t->text, kws[i]) == 0) return 1;
  }
  return 0;
}

static void skip_top_decl(Parser *p) {
  while (p_cur(p)->kind != TK_EOF) {
    if (p_is(p, "(")) { skip_balanced_group(p, "(", ")"); continue; }
    if (p_is(p, "[")) { skip_balanced_group(p, "[", "]"); continue; }
    if (p_is(p, "⟨")) { skip_balanced_group(p, "⟨", "⟩"); continue; }
    if (p_is(p, "⌜")) { skip_balanced_group(p, "⌜", "⌝"); continue; }
    if (p_is(p, "⟦")) { skip_balanced_group(p, "⟦", "⟧"); continue; }
    if (p_is(p, "{")) { skip_balanced_group(p, "{", "}"); continue; }
    if (p_cur(p)->kind == TK_NL) {
      size_t k = p->pos;
      while (k < p->len && p->toks[k].kind == TK_NL) k++;
      if (k < p->len && is_decl_cont_tok(&p->toks[k])) {
        p->pos = k;
        continue;
      }
      break;
    }
    p->pos++;
  }
}

static int demand_fn_is_low_level(const Parser *p) {
  size_t k = p->pos;
  int d = 0;
  while (k < p->len) {
    const Tok *t = &p->toks[k];
    if (d == 0 && t->kind == TK_NL) {
      size_t k2 = k;
      while (k2 < p->len && p->toks[k2].kind == TK_NL) k2++;
      if (k2 < p->len && is_decl_cont_tok(&p->toks[k2])) {
        k = k2;
        continue;
      }
      break;
    }
    if (t->kind == TK_SSA) return 1;
    if (t->kind == TK_OP &&
        (strcmp(t->text, "↦") == 0 || strcmp(t->text, "↦ₐ") == 0 || strcmp(t->text, "↦□") == 0 ||
         strcmp(t->text, "⊢") == 0 || strcmp(t->text, "∗") == 0)) return 1;
    if (t->kind == TK_DELIM && strcmp(t->text, "⌜") == 0) return 1;
    if (t->kind == TK_DELIM &&
        (strcmp(t->text, "(") == 0 || strcmp(t->text, "[") == 0 || strcmp(t->text, "{") == 0)) d++;
    else if (t->kind == TK_DELIM &&
             (strcmp(t->text, ")") == 0 || strcmp(t->text, "]") == 0 || strcmp(t->text, "}") == 0)) {
      if (d > 0) d--;
    } else if (d == 0 && t->kind == TK_IDENT &&
               (strcmp(t->text, "ghost") == 0 || strcmp(t->text, "lin") == 0)) {
      return 1;
    } else if (d == 0 && t->kind == TK_OP && strcmp(t->text, "→") == 0 &&
               k + 1u < p->len && p->toks[k + 1u].kind == TK_IDENT &&
               strcmp(p->toks[k + 1u].text, "ret") == 0) {
      return 1;
    }
    k++;
  }
  return 0;
}

L0D_API void parse_file_decls(Parser *p) {
  p_skip_nls(p);
  while (p_cur(p)->kind != TK_EOF) {
    p_skip_nls(p);
    if (p_cur(p)->kind == TK_EOF) break;

    if (p_cur(p)->kind == TK_SYM_NAME &&
        (strcmp(p_cur(p)->text, "inline") == 0 || strcmp(p_cur(p)->text, "cold") == 0)) {
      p->pos++;
      if (p_is(p, "(")) skip_balanced_group(p, "(", ")");
      continue;
    }

    if (p_is(p, "fn") || p_is(p, "proof") || p_is(p, "theorem") ||
        ((p_is(p, "tcb") || p_is(p, "total")) && strcmp(p_peek(p, 1u)->text, "fn") == 0) ||
        ((p_is(p, "export") || p_is(p, "extern")) && p_peek(p, 1u)->kind == TK_STR)) {
      skip_top_decl(p);
      continue;
    }

    if (p_eat(p, "packed") || p_is(p, "type")) {
      TypeDefInfo td;
      memset(&td, 0, sizeof(td));
      p_expect(p, "type");
      td.name = p_ident(p);
      skip_static_params(p);
      p_skip_nls(p);
      p_expect(p, "{");
      p_skip_nls(p);
      while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
        if (p_eat(p, "where")) {
          (void)parse_expr(p);
          p_skip_nls(p);
          break;
        }
        {
          char *fn = p_ident(p);
          char *ft;
          p_expect(p, ":");
          ft = parse_type_str(p);
          sl_push(&td.fnames, fn);
          sl_push(&td.ftypes, ft);
          free(fn);
          free(ft);
        }
        p_data_separators(p, 1);
      }
      p_expect(p, "}");
      g_types = (TypeDefInfo *)realloc(g_types, (g_ntypes + 1u) * sizeof(TypeDefInfo));
      g_types[g_ntypes++] = td;
      continue;
    }

    if (p_eat(p, "enum")) {
      char *ename = p_ident(p);
      skip_static_params(p);
      p_skip_nls(p);
      p_expect(p, "{");
      p_skip_nls(p);
      while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
        char *vname = p_ident(p);
        size_t arity = 0;
        Buf qn;
        if (p_eat(p, "(")) {
          FnParamInfo *ps = NULL;
          parse_param_list(p, &ps, &arity);
          p_expect(p, ")");
          free(ps);
        }
        if (p_eat(p, "where")) {
          (void)parse_expr(p);
        }
        buf_init(&qn);
        buf_printf(&qn, "%s.%s", ename, vname);
        add_enum_var(ename, vname, qn.data, arity);
        free(qn.data);
        free(vname);
        p_data_separators(p, 0);
      }
      p_expect(p, "}");
      free(ename);
      continue;
    }

    if (p_eat(p, "capability")) {
      char *cname = p_ident(p);
      skip_static_params(p);
      p_skip_nls(p);
      p_expect(p, "{");
      p_skip_nls(p);
      while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
        FnParamInfo *ps = NULL;
        size_t nps = 0;
        char *mname;
        if (!p_eat(p, "fn")) p_expect(p, "ctl");
        mname = p_ident(p);
        p_expect(p, "(");
        parse_param_list(p, &ps, &nps);
        p_expect(p, ")");
        p_expect(p, "→");
        free(parse_type_str(p));
        g_cap_methods = (CapMethodInfo *)realloc(g_cap_methods, (g_ncap_methods + 1u) * sizeof(CapMethodInfo));
        g_cap_methods[g_ncap_methods].cap_name = xstrdup(cname);
        g_cap_methods[g_ncap_methods].method_name = mname;
        g_cap_methods[g_ncap_methods].arity = nps;
        g_ncap_methods++;
        free(ps);
        p_skip_nls(p);
      }
      p_expect(p, "}");
      free(cname);
      continue;
    }

    if (p_is(p, "total") || p_is(p, "handler")) {
      HandlerDecl hd;
      FnParamInfo *hps = NULL;
      size_t nhps = 0;
      memset(&hd, 0, sizeof(hd));
      (void)p_eat(p, "total");
      p_expect(p, "handler");
      if (p_cur(p)->kind != TK_SYM_NAME) p_err(p, "expected @HandlerName");
      hd.name = xstrdup(p_cur(p)->text);
      p->pos++;
      skip_static_params(p);
      p_expect(p, "(");
      parse_param_list(p, &hps, &nhps);
      p_expect(p, ")");
      hd.state_var = (nhps > 0) ? xstrdup(hps[0].name) : xstrdup("_st");
      free(hps);
      p_expect(p, "for");
      hd.cap_name = p_ident(p);
      p_skip_nls(p);
      p_expect(p, "{");
      p_skip_nls(p);
      while (!p_is(p, "}") && p_cur(p)->kind != TK_EOF) {
        HandlerMethod hm;
        memset(&hm, 0, sizeof(hm));
        if (!p_eat(p, "fn")) p_expect(p, "ctl");
        hm.name = p_ident(p);
        p_expect(p, "(");
        parse_param_list(p, &hm.params, &hm.nparams);
        p_expect(p, ")");
        p_expect(p, "→");
        free(parse_type_str(p));
        p_skip_nls(p);
        parse_block_stmts(p, &hm.body, &hm.nbody);
        hd.methods = (HandlerMethod *)realloc(hd.methods, (hd.nmethods + 1u) * sizeof(HandlerMethod));
        hd.methods[hd.nmethods++] = hm;
        p_skip_nls(p);
      }
      p_expect(p, "}");
      g_handlers = (HandlerDecl *)realloc(g_handlers, (g_nhandlers + 1u) * sizeof(HandlerDecl));
      g_handlers[g_nhandlers++] = hd;
      continue;
    }

    if (p_eat(p, "opaque") || p_is(p, "def")) {
      DefDecl dd;
      memset(&dd, 0, sizeof(dd));
      dd.file = p_cur(p)->file;
      dd.line = p_cur(p)->line;
      p_expect(p, "def");
      dd.name = p_path(p);
      if (p_is(p, "static") || p_is(p, "[")) {
        dd.is_generic = 1;
        skip_static_params(p);
      }
      p_expect(p, "(");
      parse_param_list(p, &dd.params, &dd.nparams);
      p_expect(p, ")");
      p_expect(p, "→");
      free(parse_type_str(p));
      p_skip_nls(p);
      if (p_eat(p, "/")) {
        int d = 1;
        p_expect(p, "{");
        while (p->pos < p->len && d > 0) {
          if (p_is(p, "{")) d++;
          else if (p_is(p, "}")) d--;
          p->pos++;
        }
      }
      p_skip_nls(p);
      if (p_eat(p, "requires")) { (void)parse_expr(p); p_skip_nls(p); }
      if (p_eat(p, "ensures"))  { (void)parse_expr(p); p_skip_nls(p); }
      if (p_eat(p, "decreases")) { (void)parse_expr(p); p_skip_nls(p); }
      p_skip_nls(p);
      parse_block_stmts(p, &dd.body, &dd.nbody);
      g_defs = (DefDecl *)realloc(g_defs, (g_ndefs + 1u) * sizeof(DefDecl));
      g_defs[g_ndefs++] = dd;
      continue;
    }

    if (p_eat(p, "demand")) {
      if (p_eat(p, "def")) {
        FnParamInfo *ps = NULL;
        size_t nps = 0;
        char *nm = p_path(p);
        skip_static_params(p);
        p_expect(p, "(");
        parse_param_list(p, &ps, &nps);
        p_expect(p, ")");
        p_expect(p, "→");
        free(parse_type_str(p));
        if (p_eat(p, "/")) {
          int d = 1;
          p_expect(p, "{");
          while (p->pos < p->len && d > 0) {
            if (p_is(p, "{")) d++;
            else if (p_is(p, "}")) d--;
            p->pos++;
          }
        }
        if (p_eat(p, "requires")) (void)parse_expr(p);
        if (p_eat(p, "ensures")) (void)parse_expr(p);
        free(nm);
        free(ps);
        continue;
      }
      if (p_eat(p, "fn")) {
        DemandFnDecl df;
        if (demand_fn_is_low_level(p)) {
          skip_top_decl(p);
          continue;
        }
        memset(&df, 0, sizeof(df));
        if (p_cur(p)->kind != TK_SYM_NAME) p_err(p, "expected @name after 'demand fn'");
        df.sym_name = xstrdup(p_cur(p)->text);
        p->pos++;
        p_skip_nls(p);
        skip_static_params(p);
        p_skip_nls(p);
        p_expect(p, "(");
        parse_param_list(p, &df.params, &df.nparams);
        p_expect(p, ")");
        p_expect(p, "→");
        if (p_is(p, "(")) {
          FnParamInfo *rps = NULL;
          size_t nrps = 0;
          p->pos++;
          parse_param_list(p, &rps, &nrps);
          p_expect(p, ")");
          free(rps);
        } else {
          free(parse_type_str(p));
        }
        if (p_eat(p, "/")) {
          int d = 1;
          p_expect(p, "{");
          while (p->pos < p->len && d > 0) {
            if (p_is(p, "{")) d++;
            else if (p_is(p, "}")) d--;
            p->pos++;
          }
        }
        p_skip_nls(p);
        if (p_eat(p, "requires")) { (void)parse_expr(p); p_skip_nls(p); }
        if (p_eat(p, "ensures"))  { (void)parse_expr(p); p_skip_nls(p); }
        if (p_eat(p, "refines")) {
          Expr *ref_e = parse_expr(p);
          if (ref_e->kind == EK_CALL && ref_e->a->kind == EK_VAR) {
            df.target_name = xstrdup(ref_e->a->op);
          }
          p_skip_nls(p);
        }
        if (p_eat(p, "meets")) {
          while (p_cur(p)->kind != TK_NL && p_cur(p)->kind != TK_EOF) {
            p->pos++;
          }
        }
        g_demand_fns = (DemandFnDecl *)realloc(g_demand_fns, (g_ndemand_fns + 1u) * sizeof(DemandFnDecl));
        g_demand_fns[g_ndemand_fns++] = df;
        continue;
      }

      /* Property demand: `demand <prop> [(∀|∃) quant_binders]* [where <guard>] [needs ...]` */
      {
        DemandPropDecl dp;
        memset(&dp, 0, sizeof(dp));
        dp.file = p_cur(p)->file;
        dp.line = p_cur(p)->line;
        dp.prop = parse_expr(p);
        p_skip_nls(p);
        while (p_is(p, "∀") || p_is(p, "∃")) {
          if (p_eat(p, "∃")) dp.is_exists = 1;
          else p_expect(p, "∀");
          while (1) {
            int is_typed_group = 0;
            p_skip_nls(p);
            if (p_is(p, "(")) {
              int d = 1;
              size_t k = p->pos + 1u;
              while (k < p->len && d > 0) {
                if (p->toks[k].kind == TK_DELIM && strcmp(p->toks[k].text, "(") == 0) d++;
                else if (p->toks[k].kind == TK_DELIM && strcmp(p->toks[k].text, ")") == 0) d--;
                else if (d == 1 && strcmp(p->toks[k].text, ":") == 0) is_typed_group = 1;
                k++;
              }
            }
            if (is_typed_group) {
              FnParamInfo *qps = NULL;
              size_t nqps = 0, qi;
              p_expect(p, "(");
              parse_param_list(p, &qps, &nqps);
              p_expect(p, ")");
              for (qi = 0; qi < nqps; qi++) {
                sl_push(&dp.var_names, qps[qi].name);
                sl_push(&dp.var_types, qps[qi].type_str);
              }
              free(qps);
            } else {
              Pat *qp = parse_pat(p);
              if (p_eat(p, "∈")) {
                p_skip_nls(p);
                dp.bound_pat = qp;
                dp.bound_domain = parse_expr(p);
              } else if (qp->kind == PK_VAR) {
                char *vt = p_eat(p, ":") ? parse_type_str(p) : xstrdup("");
                sl_push(&dp.var_names, qp->text);
                sl_push(&dp.var_types, vt);
                free(vt);
              } else {
                p_err(p, "expected '∈' after pattern in quantifier");
              }
            }
            if (!p_eat(p, ",")) break;
          }
          p_skip_nls(p);
        }
        if (p_eat(p, "where")) {
          p_skip_nls(p);
          dp.guard = parse_expr(p);
          p_skip_nls(p);
        }
        if (p_eat(p, "needs")) {
          if (!p_eat(p, "proved")) {
            (void)p_eat(p, "🎲");
            if (p_is(p, "(")) {
              int d = 1;
              p->pos++;
              while (p->pos < p->len && d > 0) {
                if (p_is(p, "(")) d++;
                else if (p_is(p, ")")) d--;
                p->pos++;
              }
            }
          }
        }
        g_demand_props = (DemandPropDecl *)realloc(g_demand_props, (g_ndemand_props + 1u) * sizeof(DemandPropDecl));
        g_demand_props[g_ndemand_props++] = dp;
        continue;
      }
    }

    p_err(p, "unexpected top-level declaration");
  }
}
#else
extern void parse_file_decls(Parser *p);
#endif

typedef struct CodeGen {
  Buf hoisted;   /* hoisted closure functions */
  size_t tmp_id;
  size_t clos_id;
  int has_with;
  StrList scope_vars;
  StrList mut_ptr_vars; /* variables represented as `LemVal *lv_foo` */
  const char **lazy_names;
  const Expr **lazy_exprs;
  size_t nlazy;
  /* Optional sharded chunking context (used for large EK_LIST / EK_MATCH) */
  Buf *hdr_decls;
  struct CodeGen *all_cgs;
  Buf *all_funcs;
  size_t *all_loads;
  size_t nshards;
  size_t *chunk_seq;
  size_t *clos_seq;
} CodeGen;

#if !defined(LEM0D_PART) || LEM0D_PART == 3 || LEM0D_PART == 6 || LEM0D_PART == 8
static inline size_t cg_fresh(CodeGen *cg) {
  return ++cg->tmp_id;
}

#if !defined(LEM0D_PART) || LEM0D_PART == 6
static inline size_t cg_fresh_clos(CodeGen *cg) {
  return cg->clos_seq ? ++(*cg->clos_seq) : ++cg->clos_id;
}
#endif

static inline int cg_in_scope(const CodeGen *cg, const char *v) {
  return sl_contains(&cg->scope_vars, v) || sl_contains(&cg->mut_ptr_vars, v);
}

static inline int cg_is_mut_ptr(const CodeGen *cg, const char *v) {
  return sl_contains(&cg->mut_ptr_vars, v);
}
#endif

#if !defined(LEM0D_PART) || LEM0D_PART == 3
/* ---- Local type inference for unannotated ∀/∃ binders ---- */

static void set_inferred_type(DemandPropDecl *dp, const char *vname, const char *ty) {
  size_t i;
  if (!ty || !ty[0]) return;
  for (i = 0; i < dp->var_names.len; i++) {
    if (strcmp(dp->var_names.items[i], vname) == 0 && dp->var_types.items[i][0] == '\0') {
      free(dp->var_types.items[i]);
      dp->var_types.items[i] = xstrdup(ty);
    }
  }
}

L0D_API void infer_expr_types(DemandPropDecl *dp, const Expr *e) {
  size_t i;
  if (!e) return;
  if (e->kind == EK_CALL && e->a->kind == EK_SYM_VAR) {
    const DemandFnDecl *df = find_demand_fn(e->a->op);
    if (df) {
      for (i = 0; i < e->nargs && i < df->nparams; i++) {
        if (e->args[i]->kind == EK_VAR) {
          set_inferred_type(dp, e->args[i]->op, df->params[i].type_str);
        }
      }
    }
  }
  if (e->kind == EK_CALL && e->a->kind == EK_VAR) {
    const DefDecl *dd = find_def(e->a->op);
    if (dd) {
      for (i = 0; i < e->nargs && i < dd->nparams; i++) {
        if (e->args[i]->kind == EK_VAR) {
          set_inferred_type(dp, e->args[i]->op, dd->params[i].type_str);
        }
      }
    }
  }
  if (e->kind == EK_REC) {
    const TypeDefInfo *td = find_type_def(e->op);
    if (td) {
      for (i = 0; i < e->nargs; i++) {
        if (e->args[i]->kind == EK_VAR) {
          size_t fi;
          for (fi = 0; fi < td->fnames.len; fi++) {
            if (strcmp(td->fnames.items[fi], e->fnames[i]) == 0) {
              set_inferred_type(dp, e->args[i]->op, td->ftypes.items[fi]);
            }
          }
        }
      }
    }
  }
  if (e->kind == EK_FIELD && e->a->kind == EK_VAR) {
    /* If only one type has field `e->op`, infer it! */
    const char *found_t = NULL;
    int matches = 0;
    size_t ti, fi;
    for (ti = 0; ti < g_ntypes; ti++) {
      for (fi = 0; fi < g_types[ti].fnames.len; fi++) {
        if (strcmp(g_types[ti].fnames.items[fi], e->op) == 0) {
          found_t = g_types[ti].name;
          matches++;
        }
      }
    }
    if (matches == 1 && found_t) {
      set_inferred_type(dp, e->a->op, found_t);
    }
  }
  if (e->kind == EK_INDEX && e->b->kind == EK_VAR) {
    set_inferred_type(dp, e->b->op, "Nat");
  }
  if (e->kind == EK_BINOP &&
      (strcmp(e->op, "+") == 0 || strcmp(e->op, "-") == 0 || strcmp(e->op, "*") == 0 ||
       strcmp(e->op, "<") == 0 || strcmp(e->op, "≤") == 0 || strcmp(e->op, ">") == 0 ||
       strcmp(e->op, "≥") == 0)) {
    if (e->a->kind == EK_VAR) set_inferred_type(dp, e->a->op, "Nat");
    if (e->b->kind == EK_VAR) set_inferred_type(dp, e->b->op, "Nat");
  }
  if (e->kind == EK_UNOP && strcmp(e->op, "¬") == 0 && e->a->kind == EK_VAR) {
    set_inferred_type(dp, e->a->op, "Bool");
  }
  infer_expr_types(dp, e->a);
  infer_expr_types(dp, e->b);
  infer_expr_types(dp, e->c);
  for (i = 0; i < e->nargs; i++) infer_expr_types(dp, e->args[i]);
  for (i = 0; i < e->narms; i++) infer_expr_types(dp, e->arms[i].body);
  for (i = 0; i < e->nstmts; i++) {
    infer_expr_types(dp, e->stmts[i]->expr);
    infer_expr_types(dp, e->stmts[i]->expr2);
  }
}

/* ---- Pass 2: C99 Code Generation ---- */

L0D_API void emit_mangled(Buf *b, const char *s) {
  while (*s) {
    if (*s == '.') buf_puts(b, "__");
    else if (*s == '\'') buf_puts(b, "_p_");
    else buf_put(b, s, 1u);
    s++;
  }
}

L0D_API void emit_c_str_n(Buf *b, const char *s, size_t length) {
  size_t i;
  buf_puts(b, "\"");
  for (i = 0; i < length; i++) {
    unsigned char c = (unsigned char)s[i];
    if (c == '"') buf_puts(b, "\\\"");
    else if (c == '\\') buf_puts(b, "\\\\");
    else if (c == '\n') buf_puts(b, "\\n");
    else if (c == '\t') buf_puts(b, "\\t");
    else if (c < 32u || c >= 127u) buf_printf(b, "\\%03o", (unsigned)c);
    else buf_put(b, (const char *)&c, 1u);
  }
  buf_puts(b, "\"");
}

L0D_API void emit_c_str(Buf *b, const char *s) {
  emit_c_str_n(b, s, strlen(s));
}

static void collect_pat_vars(const Pat *pt, StrList *out) {
  size_t i;
  if (!pt) return;
  if (pt->kind == PK_VAR) {
    if (!sl_contains(out, pt->text)) sl_push(out, pt->text);
  }
  for (i = 0; i < pt->nsubs; i++) collect_pat_vars(pt->subs[i], out);
}

L0D_API void collect_free_vars_expr(const Expr *e, const CodeGen *outer, const StrList *bound, StrList *fvs);
static void collect_free_vars_stmts(Stmt *const *ss, size_t n, const CodeGen *outer, StrList *bound, StrList *fvs) {
  size_t i, j;
  for (i = 0; i < n; i++) {
    const Stmt *s = ss[i];
    collect_free_vars_expr(s->expr, outer, bound, fvs);
    collect_free_vars_expr(s->expr2, outer, bound, fvs);
    if (s->kind == SK_LET) collect_pat_vars(s->let_pat, bound);
    if (s->kind == SK_VAR && !sl_contains(bound, s->var_name)) sl_push(bound, s->var_name);
    if (s->kind == SK_ASSIGN && cg_in_scope(outer, s->var_name) &&
        !sl_contains(bound, s->var_name) && !sl_contains(fvs, s->var_name)) {
      sl_push(fvs, s->var_name);
    }
    if (s->kind == SK_FOR) {
      size_t old_len = bound->len;
      sl_push(bound, s->var_name);
      collect_free_vars_stmts(s->body, s->nbody, outer, bound, fvs);
      for (j = old_len; j < bound->len; j++) free(bound->items[j]);
      bound->len = old_len;
    } else if (s->nbody > 0) {
      collect_free_vars_stmts(s->body, s->nbody, outer, bound, fvs);
    }
  }
}

L0D_API void collect_free_vars_expr(const Expr *e, const CodeGen *outer, const StrList *bound, StrList *fvs) {
  size_t i, j;
  if (!e) return;
  if (e->kind == EK_VAR) {
    if (cg_in_scope(outer, e->op) && !sl_contains(bound, e->op) && !sl_contains(fvs, e->op)) {
      sl_push(fvs, e->op);
    }
    return;
  }
  if (e->kind == EK_FUN) {
    StrList b2;
    memset(&b2, 0, sizeof(b2));
    for (i = 0; i < bound->len; i++) sl_push(&b2, bound->items[i]);
    for (i = 0; i < e->fun_params.len; i++) sl_push(&b2, e->fun_params.items[i]);
    collect_free_vars_expr(e->a, outer, &b2, fvs);
    for (i = 0; i < b2.len; i++) free(b2.items[i]);
    free(b2.items);
    return;
  }
  if (e->kind == EK_MATCH) {
    collect_free_vars_expr(e->a, outer, bound, fvs);
    for (i = 0; i < e->narms; i++) {
      StrList b2;
      memset(&b2, 0, sizeof(b2));
      for (j = 0; j < bound->len; j++) sl_push(&b2, bound->items[j]);
      for (j = 0; j < e->arms[i].npats; j++) collect_pat_vars(e->arms[i].pats[j], &b2);
      collect_free_vars_expr(e->arms[i].body, outer, &b2, fvs);
      for (j = 0; j < b2.len; j++) free(b2.items[j]);
      free(b2.items);
    }
    return;
  }
  if (e->kind == EK_BLOCK) {
    StrList b2;
    memset(&b2, 0, sizeof(b2));
    for (i = 0; i < bound->len; i++) sl_push(&b2, bound->items[i]);
    collect_free_vars_stmts(e->stmts, e->nstmts, outer, &b2, fvs);
    for (i = 0; i < b2.len; i++) free(b2.items[i]);
    free(b2.items);
    return;
  }
  collect_free_vars_expr(e->a, outer, bound, fvs);
  collect_free_vars_expr(e->b, outer, bound, fvs);
  collect_free_vars_expr(e->c, outer, bound, fvs);
  for (i = 0; i < e->nargs; i++) collect_free_vars_expr(e->args[i], outer, bound, fvs);
}

L0D_API void emit_pat_cond(Buf *out, const Pat *pt, const char *val_c) {
  size_t i;
  switch (pt->kind) {
    case PK_WILD:
    case PK_VAR:
      buf_puts(out, "1");
      break;
    case PK_BOOL:
      buf_printf(out, "((%s).tag == LEM_BOOL && (%s).v.b == %s)", val_c, val_c, pt->text);
      break;
    case PK_INT: {
      uint64_t uv = 0;
      if (try_parse_u64_lit(pt->text, &uv)) {
        buf_printf(out, "((%s).tag == LEM_INT && lem_big_eq_u64((%s).v.big, %luULL))",
                   val_c, val_c, (unsigned long)uv);
      } else {
        buf_printf(out, "lem_val_eq((%s), lem_mk_int_str(", val_c);
        emit_c_str(out, pt->text);
        buf_puts(out, "))");
      }
      break;
    }
    case PK_STR:
      buf_printf(out, "lem_val_eq((%s), lem_mk_str_n(", val_c);
      emit_c_str_n(out, pt->text, pt->string_length);
      buf_printf(out, ", %luu))", (unsigned long)pt->string_length);
      break;
    case PK_SYMLIT:
      buf_printf(out, "((%s).tag == LEM_SYM && (%s).v.sym == ", val_c, val_c);
      emit_gsym(out, pt->text);
      buf_puts(out, ")");
      break;
    case PK_TUPLE:
      buf_printf(out, "((%s).tag == LEM_TUPLE && (%s).v.seq->len == %luu",
                 val_c, val_c, (unsigned long)pt->nsubs);
      for (i = 0; i < pt->nsubs; i++) {
        char sub_c[256];
        snprintf(sub_c, sizeof(sub_c), "(%s).v.seq->items[%luu]", val_c, (unsigned long)i);
        buf_puts(out, " && ");
        emit_pat_cond(out, pt->subs[i], sub_c);
      }
      buf_puts(out, ")");
      break;
    case PK_LIST:
      buf_printf(out, "((%s).tag == LEM_LIST && (%s).v.seq->len == %luu",
                 val_c, val_c, (unsigned long)pt->nsubs);
      for (i = 0; i < pt->nsubs; i++) {
        char sub_c[256];
        snprintf(sub_c, sizeof(sub_c), "(%s).v.seq->items[%luu]", val_c, (unsigned long)i);
        buf_puts(out, " && ");
        emit_pat_cond(out, pt->subs[i], sub_c);
      }
      buf_puts(out, ")");
      break;
    case PK_CONS: {
      char hc[256], tc[256];
      snprintf(hc, sizeof(hc), "(%s).v.seq->items[0]", val_c);
      snprintf(tc, sizeof(tc), "lem_list_slice((%s), lem_mk_u64(1u), lem_list_len((%s)))", val_c, val_c);
      buf_printf(out, "((%s).tag == LEM_LIST && (%s).v.seq->len >= 1u && ", val_c, val_c);
      emit_pat_cond(out, pt->subs[0], hc);
      buf_puts(out, " && ");
      emit_pat_cond(out, pt->subs[1], tc);
      buf_puts(out, ")");
      break;
    }
    case PK_CTOR:
      buf_printf(out, "((%s).tag == LEM_ENUM && (%s).v.en->var_sym == ", val_c, val_c);
      emit_gsym(out, pt->text);
      buf_printf(out, " && (%s).v.en->nargs == %luu", val_c, (unsigned long)pt->nsubs);
      for (i = 0; i < pt->nsubs; i++) {
        char sub_c[256];
        snprintf(sub_c, sizeof(sub_c), "(%s).v.en->args[%luu]", val_c, (unsigned long)i);
        buf_puts(out, " && ");
        emit_pat_cond(out, pt->subs[i], sub_c);
      }
      buf_puts(out, ")");
      break;
  }
}

L0D_API void emit_pat_binds(CodeGen *cg, Buf *stmts, const Pat *pt, const char *val_c) {
  size_t i;
  switch (pt->kind) {
    case PK_VAR:
      buf_puts(stmts, "LemVal lv_");
      emit_mangled(stmts, pt->text);
      buf_printf(stmts, " = (%s);\n(void)lv_", val_c);
      emit_mangled(stmts, pt->text);
      buf_puts(stmts, ";\n");
      if (!sl_contains(&cg->scope_vars, pt->text)) {
        sl_push(&cg->scope_vars, pt->text);
      }
      break;
    case PK_TUPLE:
    case PK_LIST:
      for (i = 0; i < pt->nsubs; i++) {
        size_t tid = cg_fresh(cg);
        char sub_c[64];
        snprintf(sub_c, sizeof(sub_c), "_pt_%lu", (unsigned long)tid);
        buf_printf(stmts, "LemVal %s = (%s).v.seq->items[%luu];\n(void)%s;\n",
                   sub_c, val_c, (unsigned long)i, sub_c);
        emit_pat_binds(cg, stmts, pt->subs[i], sub_c);
      }
      break;
    case PK_CONS: {
      size_t hid = cg_fresh(cg), tid = cg_fresh(cg);
      char hc[64], tc[64];
      snprintf(hc, sizeof(hc), "_ph_%lu", (unsigned long)hid);
      snprintf(tc, sizeof(tc), "_ptl_%lu", (unsigned long)tid);
      buf_printf(stmts, "LemVal %s = (%s).v.seq->items[0];\n(void)%s;\n", hc, val_c, hc);
      buf_printf(stmts, "LemVal %s = lem_list_slice((%s), lem_mk_u64(1u), lem_list_len((%s)));\n(void)%s;\n",
                 tc, val_c, val_c, tc);
      emit_pat_binds(cg, stmts, pt->subs[0], hc);
      emit_pat_binds(cg, stmts, pt->subs[1], tc);
      break;
    }
    case PK_CTOR:
      for (i = 0; i < pt->nsubs; i++) {
        size_t tid = cg_fresh(cg);
        char sub_c[64];
        snprintf(sub_c, sizeof(sub_c), "_pc_%lu", (unsigned long)tid);
        buf_printf(stmts, "LemVal %s = (%s).v.en->args[%luu];\n(void)%s;\n",
                   sub_c, val_c, (unsigned long)i, sub_c);
        emit_pat_binds(cg, stmts, pt->subs[i], sub_c);
      }
      break;
    default:
      break;
  }
}

L0D_API size_t expr_weight(const Expr *e);
#ifdef LEM0D_PART
extern char *emit_expr(CodeGen *cg, Buf *stmts, const Expr *e);
#else
static char *emit_expr(CodeGen *cg, Buf *stmts, const Expr *e);
#endif
L0D_API void emit_block_into(CodeGen *cg, Buf *stmts, Stmt *const *ss, size_t n, const char *res_var);

L0D_API int expr_has_return(const Expr *e);
static int stmts_has_return(Stmt *const *ss, size_t n) {
  size_t i;
  for (i = 0; i < n; i++) {
    if (ss[i]->kind == SK_RETURN) return 1;
    if (expr_has_return(ss[i]->expr) || expr_has_return(ss[i]->expr2)) return 1;
    if (stmts_has_return(ss[i]->body, ss[i]->nbody)) return 1;
    if (stmts_has_return(ss[i]->else_body, ss[i]->nelse)) return 1;
  }
  return 0;
}

L0D_API int expr_has_return(const Expr *e) {
  size_t i;
  if (!e) return 0;
  if (e->kind == EK_FUN) return 0;
  if (expr_has_return(e->a) || expr_has_return(e->b) || expr_has_return(e->c)) return 1;
  for (i = 0; i < e->nargs; i++) if (expr_has_return(e->args[i])) return 1;
  for (i = 0; i < e->narms; i++) if (expr_has_return(e->arms[i].body)) return 1;
  return stmts_has_return(e->stmts, e->nstmts);
}

static int expr_has_chunkable_match(const Expr *e);
L0D_API int stmts_has_chunkable_match(Stmt *const *ss, size_t n) {
  size_t i;
  for (i = 0; i < n; i++) {
    if (expr_has_chunkable_match(ss[i]->expr) || expr_has_chunkable_match(ss[i]->expr2)) return 1;
    if (stmts_has_chunkable_match(ss[i]->body, ss[i]->nbody)) return 1;
    if (stmts_has_chunkable_match(ss[i]->else_body, ss[i]->nelse)) return 1;
  }
  return 0;
}

static int expr_has_chunkable_match(const Expr *e) {
  size_t i;
  if (!e) return 0;
  if (e->kind == EK_MATCH && e->narms >= 8u && !expr_has_return(e)) return 1;
  if (expr_has_chunkable_match(e->a) || expr_has_chunkable_match(e->b) || expr_has_chunkable_match(e->c)) return 1;
  for (i = 0; i < e->nargs; i++) if (expr_has_chunkable_match(e->args[i])) return 1;
  for (i = 0; i < e->narms; i++) if (expr_has_chunkable_match(e->arms[i].body)) return 1;
  return stmts_has_chunkable_match(e->stmts, e->nstmts);
}
#else
extern void infer_expr_types(DemandPropDecl *dp, const Expr *e);
extern void emit_mangled(Buf *b, const char *s);
extern void emit_c_str_n(Buf *b, const char *s, size_t length);
extern void emit_c_str(Buf *b, const char *s);
extern void collect_free_vars_expr(const Expr *e, const CodeGen *outer, const StrList *bound, StrList *fvs);
extern void emit_pat_cond(Buf *out, const Pat *pt, const char *val_c);
extern void emit_pat_binds(CodeGen *cg, Buf *stmts, const Pat *pt, const char *val_c);
extern int expr_has_return(const Expr *e);
extern int stmts_has_chunkable_match(Stmt *const *ss, size_t n);
extern void emit_block_into(CodeGen *cg, Buf *stmts, Stmt *const *ss, size_t n, const char *res_var);
extern int stmts_use_with(Stmt *const *ss, size_t n);
extern size_t stmts_weight(Stmt *const *ss, size_t n);
extern size_t expr_weight(const Expr *e);
#endif

#if !defined(LEM0D_PART) || LEM0D_PART == 6
L0D_API char *qual_expr_name(const Expr *e) {
  if (e->kind == EK_VAR) return xstrdup(e->op);
  if (e->kind == EK_FIELD && e->a->kind == EK_VAR) {
    Buf b;
    buf_init(&b);
    buf_printf(&b, "%s.%s", e->a->op, e->op);
    return b.data;
  }
  return NULL;
}

#ifdef LEM0D_PART
extern char *emit_expr_call(CodeGen *cg, Buf *stmts, const Expr *e);
#else
static char *emit_expr_call(CodeGen *cg, Buf *stmts, const Expr *e);
#endif

L0D_API char *emit_expr(CodeGen *cg, Buf *stmts, const Expr *e) {
  Buf res;
  size_t i;
  buf_init(&res);

  switch (e->kind) {
    case EK_UNIT:
      buf_puts(&res, "lem_mk_unit()");
      return res.data;
    case EK_BOOL:
      buf_printf(&res, "lem_mk_bool(%s)", e->op);
      return res.data;
    case EK_INT: {
      uint64_t uv = 0;
      if (try_parse_u64_lit(e->op, &uv)) {
        buf_printf(&res, "lem_mk_u64(%luULL)", (unsigned long)uv);
      } else {
        buf_puts(&res, "lem_mk_int_str(");
        emit_c_str(&res, e->op);
        buf_puts(&res, ")");
      }
      return res.data;
    }
    case EK_STR: {
      size_t slen = e->string_length;
      if (slen > 256u) {
        size_t tid = cg_fresh(cg), si;
        buf_printf(stmts, "static const char _sb_%lu[%luu] = {", (unsigned long)tid, (unsigned long)(slen + 1u));
        for (si = 0; si < slen; si++) {
          if (si > 0) buf_puts(stmts, ",");
          buf_printf(stmts, "%d", (int)(unsigned char)e->op[si]);
        }
        buf_puts(stmts, ",0};\n");
        buf_printf(&res, "lem_mk_str_n(_sb_%lu, %luu)", (unsigned long)tid, (unsigned long)slen);
        return res.data;
      }
      buf_printf(&res, "lem_mk_str_n(");
      emit_c_str_n(&res, e->op, slen);
      buf_printf(&res, ", %luu)", (unsigned long)slen);
      return res.data;
    }
    case EK_SYMLIT:
      buf_puts(&res, "lem_mk_sym_id(");
      emit_gsym(&res, e->op);
      buf_puts(&res, ")");
      return res.data;
    case EK_SYM_VAR:
      fprintf(stderr, "%s:%d: bare @%s value reference unsupported without call\n", e->file, e->line, e->op);
      exit(1);
    case EK_VAR:
      if (cg->nlazy > 0u) {
        size_t li;
        for (li = cg->nlazy; li > 0u; li--) {
          if (strcmp(cg->lazy_names[li - 1u], e->op) == 0) {
            size_t saved_nlazy = cg->nlazy;
            char *lc;
            cg->nlazy = 0u;
            lc = emit_expr(cg, stmts, cg->lazy_exprs[li - 1u]);
            cg->nlazy = saved_nlazy;
            free(res.data);
            return lc;
          }
        }
      }
      if (cg_is_mut_ptr(cg, e->op)) {
        buf_puts(&res, "(*lv_");
        emit_mangled(&res, e->op);
        buf_puts(&res, ")");
        return res.data;
      }
      if (cg_in_scope(cg, e->op)) {
        buf_puts(&res, "lv_");
        emit_mangled(&res, e->op);
        return res.data;
      }
      if (strcmp(e->op, "none") == 0) {
        buf_puts(&res, "lem_mk_none()");
        return res.data;
      }
      if (find_enum_var(e->op)) {
        buf_puts(&res, "lem_mk_enum(");
        emit_gsym(&res, e->op);
        buf_puts(&res, ", 0u, NULL)");
        return res.data;
      }
      if (find_def(e->op)) {
        const DefDecl *dd = find_def(e->op);
        size_t cid = cg_fresh_clos(cg);
        buf_printf(&cg->hoisted,
                   "static LemVal lem_clos_fn_%lu(LemVal *lem_env, size_t lem_nargs, const LemVal *lem_args) {\n"
                   "(void)lem_env; (void)lem_nargs; (void)lem_args;\nreturn lem_fn_",
                   (unsigned long)cid);
        emit_mangled(&cg->hoisted, dd->name);
        buf_puts(&cg->hoisted, "(");
        for (i = 0; i < dd->nparams; i++) {
          if (i > 0) buf_puts(&cg->hoisted, ", ");
          buf_printf(&cg->hoisted, "lem_args[%luu]", (unsigned long)i);
        }
        buf_puts(&cg->hoisted, ");\n}\n\n");
        buf_printf(&res, "lem_mk_clos(lem_clos_fn_%lu, 0u, NULL)", (unsigned long)cid);
        return res.data;
      }
      fprintf(stderr, "%s:%d: unbound variable '%s'\n", e->file, e->line, e->op);
      exit(1);

    case EK_TUPLE:
    case EK_LIST: {
      size_t tid = cg_fresh(cg);
      if (e->nargs == 0) {
        buf_printf(stmts, "LemVal _sq_%lu = %s(0u, NULL);\n",
                   (unsigned long)tid, (e->kind == EK_TUPLE) ? "lem_mk_tuple" : "lem_mk_list");
      } else if (e->kind == EK_LIST && e->nargs >= 24u && cg->nshards > 1u &&
                 cg->mut_ptr_vars.len == 0u && cg->scope_vars.len <= 8u && !cg->has_with) {
        size_t chunk_sz = 12u;
        size_t pos;
        buf_printf(stmts, "LemVal _sqa_%lu[%luu];\n", (unsigned long)tid, (unsigned long)e->nargs);
        for (pos = 0; pos < e->nargs; pos += chunk_sz) {
          size_t end = (pos + chunk_sz < e->nargs) ? (pos + chunk_sz) : e->nargs;
          size_t cid = ++(*cg->chunk_seq);
          size_t best = 0u, si, k, w = 0u;
          CodeGen sub;
          Buf *dst_f;
          for (k = pos; k < end; k++) w += expr_weight(e->args[k]);
          for (si = 1u; si < cg->nshards; si++) {
            if (cg->all_loads[si] < cg->all_loads[best]) best = si;
          }
          cg->all_loads[best] += w;
          dst_f = &cg->all_funcs[best];
          memset(&sub, 0, sizeof(sub));
          buf_init(&sub.hoisted);
          sub.tmp_id = cg->all_cgs[best].tmp_id;
          sub.clos_id = cg->all_cgs[best].clos_id;
          sub.clos_seq = cg->clos_seq;
          for (k = 0; k < cg->scope_vars.len; k++) sl_push(&sub.scope_vars, cg->scope_vars.items[k]);

          buf_printf(cg->hdr_decls, "void lem_lchunk_%lu(LemVal *_dst", (unsigned long)cid);
          buf_printf(dst_f, "void lem_lchunk_%lu(LemVal *_dst", (unsigned long)cid);
          for (k = 0; k < cg->scope_vars.len; k++) {
            buf_puts(cg->hdr_decls, ", LemVal lv_");
            emit_mangled(cg->hdr_decls, cg->scope_vars.items[k]);
            buf_puts(dst_f, ", LemVal lv_");
            emit_mangled(dst_f, cg->scope_vars.items[k]);
          }
          buf_puts(cg->hdr_decls, ");\n");
          buf_puts(dst_f, ") {\n");
          for (k = 0; k < cg->scope_vars.len; k++) {
            buf_puts(dst_f, "(void)lv_");
            emit_mangled(dst_f, cg->scope_vars.items[k]);
            buf_puts(dst_f, ";\n");
          }
          for (k = pos; k < end; k++) {
            char *sub_e = emit_expr(&sub, dst_f, e->args[k]);
            buf_printf(dst_f, "_dst[%luu] = %s;\n", (unsigned long)(k - pos), sub_e);
            free(sub_e);
          }
          buf_puts(dst_f, "}\n\n");
          cg->all_cgs[best].tmp_id = sub.tmp_id;
          cg->all_cgs[best].clos_id = sub.clos_id;
          if (sub.hoisted.len > 0) buf_put(&cg->all_cgs[best].hoisted, sub.hoisted.data, sub.hoisted.len);
          free(sub.hoisted.data);
          for (k = 0; k < sub.scope_vars.len; k++) free(sub.scope_vars.items[k]);
          free(sub.scope_vars.items);

          buf_printf(stmts, "lem_lchunk_%lu(_sqa_%lu + %luu", (unsigned long)cid,
                     (unsigned long)tid, (unsigned long)pos);
          for (k = 0; k < cg->scope_vars.len; k++) {
            buf_puts(stmts, ", lv_");
            emit_mangled(stmts, cg->scope_vars.items[k]);
          }
          buf_puts(stmts, ");\n");
        }
        buf_printf(stmts, "LemVal _sq_%lu = lem_mk_list(%luu, _sqa_%lu);\n",
                   (unsigned long)tid, (unsigned long)e->nargs, (unsigned long)tid);
      } else {
        buf_printf(stmts, "LemVal _sqa_%lu[%luu];\n", (unsigned long)tid, (unsigned long)e->nargs);
        for (i = 0; i < e->nargs; i++) {
          char * sub = emit_expr(cg, stmts, e->args[i]);
          buf_printf(stmts, "_sqa_%lu[%luu] = %s;\n", (unsigned long)tid, (unsigned long)i, sub);
          free(sub);
        }
        buf_printf(stmts, "LemVal _sq_%lu = %s(%luu, _sqa_%lu);\n",
                   (unsigned long)tid,
                   (e->kind == EK_TUPLE) ? "lem_mk_tuple" : "lem_mk_list",
                   (unsigned long)e->nargs, (unsigned long)tid);
      }
      buf_printf(&res, "_sq_%lu", (unsigned long)tid);
      return res.data;
    }

    case EK_REC: {
      size_t tid = cg_fresh(cg);
      if (e->nargs == 0) {
        buf_printf(stmts, "LemVal _rc_%lu = lem_mk_rec(", (unsigned long)tid);
        emit_gsym(stmts, e->op);
        buf_puts(stmts, ", 0u, NULL, NULL);\n");
      } else {
        buf_printf(stmts, "uint32_t _rcn_%lu[%luu];\nLemVal _rcv_%lu[%luu];\n",
                   (unsigned long)tid, (unsigned long)e->nargs,
                   (unsigned long)tid, (unsigned long)e->nargs);
        for (i = 0; i < e->nargs; i++) {
          char *fv = emit_expr(cg, stmts, e->args[i]);
          buf_printf(stmts, "_rcn_%lu[%luu] = ", (unsigned long)tid, (unsigned long)i);
          emit_gsym(stmts, e->fnames[i]);
          buf_puts(stmts, ";\n");
          buf_printf(stmts, "_rcv_%lu[%luu] = %s;\n", (unsigned long)tid, (unsigned long)i, fv);
          free(fv);
        }
        buf_printf(stmts, "LemVal _rc_%lu = lem_mk_rec(", (unsigned long)tid);
        emit_gsym(stmts, e->op);
        buf_printf(stmts, ", %luu, _rcn_%lu, _rcv_%lu);\n",
                   (unsigned long)e->nargs, (unsigned long)tid, (unsigned long)tid);
      }
      buf_printf(&res, "_rc_%lu", (unsigned long)tid);
      return res.data;
    }

    case EK_REC_WITH: {
      size_t tid = cg_fresh(cg);
      char *base_c = emit_expr(cg, stmts, e->a);
      buf_printf(stmts, "LemVal _rwb_%lu = %s;\n", (unsigned long)tid, base_c);
      free(base_c);
      buf_printf(stmts, "uint32_t _rwn_%lu[%luu];\nLemVal _rwv_%lu[%luu];\n",
                 (unsigned long)tid, (unsigned long)e->nargs,
                 (unsigned long)tid, (unsigned long)e->nargs);
      for (i = 0; i < e->nargs; i++) {
        char *fv = emit_expr(cg, stmts, e->args[i]);
        buf_printf(stmts, "_rwn_%lu[%luu] = ", (unsigned long)tid, (unsigned long)i);
        emit_gsym(stmts, e->fnames[i]);
        buf_puts(stmts, ";\n");
        buf_printf(stmts, "_rwv_%lu[%luu] = %s;\n", (unsigned long)tid, (unsigned long)i, fv);
        free(fv);
      }
      buf_printf(stmts, "LemVal _rw_%lu = lem_rec_with(_rwb_%lu, %luu, _rwn_%lu, _rwv_%lu);\n",
                 (unsigned long)tid, (unsigned long)tid, (unsigned long)e->nargs,
                 (unsigned long)tid, (unsigned long)tid);
      buf_printf(&res, "_rw_%lu", (unsigned long)tid);
      return res.data;
    }

    case EK_FIELD: {
      char *q = qual_expr_name(e);
      if (q) {
        if (strcmp(q, "Map.empty") == 0) {
          free(q);
          buf_puts(&res, "lem_map_empty()");
          return res.data;
        }
        if (strcmp(q, "Set.empty") == 0) {
          free(q);
          buf_puts(&res, "lem_set_empty()");
          return res.data;
        }
        if (strcmp(q, "Symbol.ofString") == 0 && !cg_in_scope(cg, e->a->op)) {
          size_t cid = cg_fresh_clos(cg);
          buf_printf(&cg->hoisted,
                     "static LemVal lem_clos_fn_%lu(LemVal *lem_env, size_t lem_nargs, const LemVal *lem_args) {\n"
                     "(void)lem_env; (void)lem_nargs;\nreturn lem_sym_of_str(lem_args[0]);\n}\n\n",
                     (unsigned long)cid);
          free(q);
          buf_printf(&res, "lem_mk_clos(lem_clos_fn_%lu, 0u, NULL)", (unsigned long)cid);
          return res.data;
        }
        if (find_enum_var(q) && !cg_in_scope(cg, e->a->op)) {
          buf_puts(&res, "lem_mk_enum(");
          emit_gsym(&res, q);
          buf_puts(&res, ", 0u, NULL)");
          free(q);
          return res.data;
        }
        free(q);
      }
      {
        char *ac = emit_expr(cg, stmts, e->a);
        if (strcmp(e->op, "length") == 0) {
          buf_printf(&res, "lem_list_len(%s)", ac);
        } else {
          buf_printf(&res, "lem_rec_get(%s, ", ac);
          emit_gsym(&res, e->op);
          buf_puts(&res, ")");
        }
        free(ac);
        return res.data;
      }
    }

    case EK_TUPLE_PROJ: {
      char *ac = emit_expr(cg, stmts, e->a);
      buf_printf(&res, "lem_tuple_proj(%s, %luu)", ac, (unsigned long)e->proj_idx);
      free(ac);
      return res.data;
    }

    case EK_INDEX: {
      size_t tid = cg_fresh(cg);
      char *ac = emit_expr(cg, stmts, e->a);
      char *bc = emit_expr(cg, stmts, e->b);
      buf_printf(stmts, "LemVal _ix_%lu = lem_list_idx(%s, %s);\n", (unsigned long)tid, ac, bc);
      free(ac);
      free(bc);
      buf_printf(&res, "_ix_%lu", (unsigned long)tid);
      return res.data;
    }

    case EK_METHOD:
    case EK_CALL:
      free(res.data);
      return emit_expr_call(cg, stmts, e);

    case EK_UNOP: {
      char *ac = emit_expr(cg, stmts, e->a);
      if (strcmp(e->op, "¬") == 0) {
        buf_printf(&res, "lem_mk_bool(!(%s).v.b)", ac);
      } else {
        buf_printf(&res, "lem_int_neg(%s)", ac);
      }
      free(ac);
      return res.data;
    }

    case EK_BINOP: {
      size_t tid = cg_fresh(cg);
      if (strcmp(e->op, "∧") == 0) {
        char *ac = emit_expr(cg, stmts, e->a);
        buf_printf(stmts, "LemVal _and_%lu = lem_mk_bool(0);\nif ((%s).v.b) {\n", (unsigned long)tid, ac);
        free(ac);
        {
          char *bc = emit_expr(cg, stmts, e->b);
          buf_printf(stmts, "_and_%lu = lem_mk_bool((%s).v.b);\n}\n", (unsigned long)tid, bc);
          free(bc);
        }
        buf_printf(&res, "_and_%lu", (unsigned long)tid);
        return res.data;
      }
      if (strcmp(e->op, "∨") == 0 || strcmp(e->op, "→") == 0) {
        int is_imp = (strcmp(e->op, "→") == 0);
        char *ac = emit_expr(cg, stmts, e->a);
        buf_printf(stmts, "LemVal _or_%lu = lem_mk_bool(1);\nif (%s(%s).v.b) {\n",
                   (unsigned long)tid, is_imp ? "" : "!", ac);
        free(ac);
        {
          char *bc = emit_expr(cg, stmts, e->b);
          buf_printf(stmts, "_or_%lu = lem_mk_bool((%s).v.b);\n}\n", (unsigned long)tid, bc);
          free(bc);
        }
        buf_printf(&res, "_or_%lu", (unsigned long)tid);
        return res.data;
      }
      {
        char *ac = emit_expr(cg, stmts, e->a);
        char *bc = emit_expr(cg, stmts, e->b);
        if (strcmp(e->op, "+") == 0) buf_printf(stmts, "LemVal _bo_%lu = lem_int_add(%s, %s);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "-") == 0) buf_printf(stmts, "LemVal _bo_%lu = lem_int_sub(%s, %s);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "*") == 0) buf_printf(stmts, "LemVal _bo_%lu = lem_int_mul(%s, %s);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "/") == 0) buf_printf(stmts, "LemVal _bo_%lu = lem_int_div(%s, %s);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "mod") == 0) buf_printf(stmts, "LemVal _bo_%lu = lem_int_mod(%s, %s);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "::") == 0) buf_printf(stmts, "LemVal _bo_%lu = lem_list_cons(%s, %s);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "++") == 0) buf_printf(stmts, "LemVal _bo_%lu = lem_concat(%s, %s);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "..") == 0) buf_printf(stmts, "LemVal _bo_%lu = lem_list_range2(%s, %s);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "==") == 0 || strcmp(e->op, "↔") == 0)
          buf_printf(stmts, "LemVal _bo_%lu = lem_mk_bool(lem_val_eq(%s, %s));\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "≠") == 0)
          buf_printf(stmts, "LemVal _bo_%lu = lem_mk_bool(!lem_val_eq(%s, %s));\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "<") == 0)
          buf_printf(stmts, "LemVal _bo_%lu = lem_mk_bool(lem_val_cmp(%s, %s) < 0);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "≤") == 0)
          buf_printf(stmts, "LemVal _bo_%lu = lem_mk_bool(lem_val_cmp(%s, %s) <= 0);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, ">") == 0)
          buf_printf(stmts, "LemVal _bo_%lu = lem_mk_bool(lem_val_cmp(%s, %s) > 0);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "≥") == 0)
          buf_printf(stmts, "LemVal _bo_%lu = lem_mk_bool(lem_val_cmp(%s, %s) >= 0);\n", (unsigned long)tid, ac, bc);
        else if (strcmp(e->op, "∈") == 0)
          buf_printf(stmts, "LemVal _bo_%lu = lem_mk_bool(lem_in_bool(%s, %s));\n", (unsigned long)tid, ac, bc);
        else {
          fprintf(stderr, "%s:%d: unhandled binop '%s'\n", e->file, e->line, e->op);
          exit(1);
        }
        free(ac);
        free(bc);
        buf_printf(&res, "_bo_%lu", (unsigned long)tid);
        return res.data;
      }
    }

    case EK_IF: {
      size_t tid = cg_fresh(cg);
      char rvar[64];
      char *cc = emit_expr(cg, stmts, e->a);
      snprintf(rvar, sizeof(rvar), "_if_%lu", (unsigned long)tid);
      buf_printf(stmts, "LemVal %s = lem_mk_unit();\nif ((%s).v.b) {\n", rvar, cc);
      free(cc);
      {
        size_t old_sc = cg->scope_vars.len;
        char *tc = emit_expr(cg, stmts, e->b);
        buf_printf(stmts, "%s = %s;\n}\n", rvar, tc);
        free(tc);
        while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
      }
      if (e->c) {
        size_t old_sc = cg->scope_vars.len;
        buf_puts(stmts, "else {\n");
        {
          char *ec = emit_expr(cg, stmts, e->c);
          buf_printf(stmts, "%s = %s;\n}\n", rvar, ec);
          free(ec);
        }
        while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
      }
      buf_puts(&res, rvar);
      return res.data;
    }

    case EK_MATCH: {
      size_t tid = cg_fresh(cg);
      char svar[64], rvar[64];
      char *sc = emit_expr(cg, stmts, e->a);
      snprintf(svar, sizeof(svar), "_ms_%lu", (unsigned long)tid);
      snprintf(rvar, sizeof(rvar), "_mr_%lu", (unsigned long)tid);
      buf_printf(stmts, "LemVal %s = %s;\nLemVal %s = lem_mk_unit();\n", svar, sc, rvar);
      free(sc);
      if (e->narms >= 8u && cg->nshards > 1u &&
          cg->mut_ptr_vars.len == 0u && cg->scope_vars.len <= 12u && !cg->has_with &&
          !expr_has_return(e)) {
        size_t chunk_sz = 3u;
        size_t pos;
        for (pos = 0; pos < e->narms; pos += chunk_sz) {
          size_t end = (pos + chunk_sz < e->narms) ? (pos + chunk_sz) : e->narms;
          size_t cid = ++(*cg->chunk_seq);
          size_t best = 0u, si, k, w = 0u;
          CodeGen sub;
          Buf fn_buf;
          for (k = pos; k < end; k++) w += 2u + expr_weight(e->arms[k].body);
          for (si = 1u; si < cg->nshards; si++) {
            if (cg->all_loads[si] < cg->all_loads[best]) best = si;
          }
          cg->all_loads[best] += w;
          memset(&sub, 0, sizeof(sub));
          buf_init(&sub.hoisted);
          buf_init(&fn_buf);
          sub.tmp_id = cg->all_cgs[best].tmp_id;
          sub.clos_id = cg->all_cgs[best].clos_id;
          sub.clos_seq = cg->clos_seq;
          for (k = 0; k < cg->scope_vars.len; k++) sl_push(&sub.scope_vars, cg->scope_vars.items[k]);

          buf_printf(cg->hdr_decls, "int lem_mchunk_%lu(LemVal _ms, LemVal *_mr", (unsigned long)cid);
          buf_printf(&fn_buf, "int lem_mchunk_%lu(LemVal _ms, LemVal *_mr", (unsigned long)cid);
          for (k = 0; k < cg->scope_vars.len; k++) {
            buf_puts(cg->hdr_decls, ", LemVal lv_");
            emit_mangled(cg->hdr_decls, cg->scope_vars.items[k]);
            buf_puts(&fn_buf, ", LemVal lv_");
            emit_mangled(&fn_buf, cg->scope_vars.items[k]);
          }
          buf_puts(cg->hdr_decls, ");\n");
          buf_puts(&fn_buf, ") {\n(void)_ms; (void)_mr;\n");
          for (k = 0; k < cg->scope_vars.len; k++) {
            buf_puts(&fn_buf, "(void)lv_");
            emit_mangled(&fn_buf, cg->scope_vars.items[k]);
            buf_puts(&fn_buf, ";\n");
          }
          for (k = pos; k < end; k++) {
            size_t pi, old_sc = sub.scope_vars.len;
            buf_printf(&fn_buf, "%sif (", (k == pos) ? "" : "else ");
            for (pi = 0; pi < e->arms[k].npats; pi++) {
              if (pi > 0) buf_puts(&fn_buf, " || ");
              emit_pat_cond(&fn_buf, e->arms[k].pats[pi], "_ms");
            }
            buf_puts(&fn_buf, ") {\n");
            if (e->arms[k].npats == 1u) {
              emit_pat_binds(&sub, &fn_buf, e->arms[k].pats[0], "_ms");
            }
            {
              char *bc = emit_expr(&sub, &fn_buf, e->arms[k].body);
              buf_printf(&fn_buf, "*_mr = %s;\nreturn 1;\n}\n", bc);
              free(bc);
            }
            while (sub.scope_vars.len > old_sc) free(sub.scope_vars.items[--sub.scope_vars.len]);
          }
          buf_puts(&fn_buf, "return 0;\n}\n\n");
          cg->all_cgs[best].tmp_id = sub.tmp_id;
          cg->all_cgs[best].clos_id = sub.clos_id;
          if (sub.hoisted.len > 0) buf_put(&cg->all_cgs[best].hoisted, sub.hoisted.data, sub.hoisted.len);
          buf_put(&cg->all_cgs[best].hoisted, fn_buf.data, fn_buf.len);
          free(sub.hoisted.data);
          free(fn_buf.data);
          for (k = 0; k < sub.scope_vars.len; k++) free(sub.scope_vars.items[k]);
          free(sub.scope_vars.items);

          buf_printf(stmts, "if (!lem_mchunk_%lu(%s, &%s", (unsigned long)cid, svar, rvar);
          for (k = 0; k < cg->scope_vars.len; k++) {
            buf_puts(stmts, ", lv_");
            emit_mangled(stmts, cg->scope_vars.items[k]);
          }
          buf_puts(stmts, "))\n");
        }
        buf_printf(stmts, "{ fprintf(stderr, \"lemmy0: non-exhaustive match at %s:%d\\n\"); exit(2); }\n",
                   e->file, e->line);
      } else {
        for (i = 0; i < e->narms; i++) {
          size_t pi, old_sc = cg->scope_vars.len;
          buf_printf(stmts, "%sif (", (i == 0) ? "" : "else ");
          for (pi = 0; pi < e->arms[i].npats; pi++) {
            if (pi > 0) buf_puts(stmts, " || ");
            emit_pat_cond(stmts, e->arms[i].pats[pi], svar);
          }
          buf_puts(stmts, ") {\n");
          if (e->arms[i].npats == 1u) {
            emit_pat_binds(cg, stmts, e->arms[i].pats[0], svar);
          }
          {
            char *bc = emit_expr(cg, stmts, e->arms[i].body);
            buf_printf(stmts, "%s = %s;\n}\n", rvar, bc);
            free(bc);
          }
          while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
        }
        buf_printf(stmts, "else { fprintf(stderr, \"lemmy0: non-exhaustive match at %s:%d\\n\"); exit(2); }\n",
                   e->file, e->line);
      }
      buf_puts(&res, rvar);
      return res.data;
    }

    case EK_BLOCK: {
      size_t tid = cg_fresh(cg);
      char rvar[64];
      size_t old_sc = cg->scope_vars.len;
      snprintf(rvar, sizeof(rvar), "_blk_%lu", (unsigned long)tid);
      buf_printf(stmts, "LemVal %s = lem_mk_unit();\n{\n", rvar);
      emit_block_into(cg, stmts, e->stmts, e->nstmts, rvar);
      buf_puts(stmts, "}\n");
      while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
      buf_puts(&res, rvar);
      return res.data;
    }

    case EK_FUN: {
      int shard_clos = (cg->nshards > 1u && cg->hdr_decls && cg->chunk_seq && expr_weight(e->a) >= 4u);
      size_t best = 0u, cid;
      size_t tid = cg_fresh(cg);
      StrList bound, fvs;
      CodeGen sub_cg;
      Buf fn_body;
      char *body_c;
      char cname[64];
      memset(&bound, 0, sizeof(bound));
      memset(&fvs, 0, sizeof(fvs));
      for (i = 0; i < e->fun_params.len; i++) sl_push(&bound, e->fun_params.items[i]);
      collect_free_vars_expr(e->a, cg, &bound, &fvs);

      memset(&sub_cg, 0, sizeof(sub_cg));
      buf_init(&sub_cg.hoisted);
      if (shard_clos) {
        size_t si, w = 2u + expr_weight(e->a);
        cid = ++(*cg->chunk_seq);
        snprintf(cname, sizeof(cname), "lem_sclos_fn_%lu", (unsigned long)cid);
        for (si = 1u; si < cg->nshards; si++) {
          if (cg->all_loads[si] < cg->all_loads[best]) best = si;
        }
        cg->all_loads[best] += w;
        sub_cg.tmp_id = cg->all_cgs[best].tmp_id + 10000u;
        sub_cg.clos_id = cg->all_cgs[best].clos_id;
        sub_cg.hdr_decls = cg->hdr_decls;
        sub_cg.all_cgs = cg->all_cgs;
        sub_cg.all_funcs = cg->all_funcs;
        sub_cg.all_loads = cg->all_loads;
        sub_cg.nshards = cg->nshards;
        sub_cg.chunk_seq = cg->chunk_seq;
        sub_cg.clos_seq = cg->clos_seq;
        buf_printf(cg->hdr_decls,
                   "LemVal %s(LemVal *lem_env, size_t lem_nargs, const LemVal *lem_args);\n",
                   cname);
      } else {
        cid = cg_fresh_clos(cg);
        snprintf(cname, sizeof(cname), "lem_clos_fn_%lu", (unsigned long)cid);
        sub_cg.tmp_id = cg->tmp_id + 10000u;
        sub_cg.clos_id = cg->clos_id;
        sub_cg.clos_seq = cg->clos_seq;
      }
      for (i = 0; i < fvs.len; i++) sl_push(&sub_cg.scope_vars, fvs.items[i]);
      for (i = 0; i < e->fun_params.len; i++) sl_push(&sub_cg.scope_vars, e->fun_params.items[i]);

      buf_init(&fn_body);
      buf_printf(&fn_body,
                 "%sLemVal %s(LemVal *lem_env, size_t lem_nargs, const LemVal *lem_args) {\n"
                 "(void)lem_env; (void)lem_nargs; (void)lem_args;\n",
                 shard_clos ? "" : "static ", cname);
      for (i = 0; i < fvs.len; i++) {
        buf_puts(&fn_body, "LemVal lv_");
        emit_mangled(&fn_body, fvs.items[i]);
        buf_printf(&fn_body, " = lem_env[%luu]; (void)lv_", (unsigned long)i);
        emit_mangled(&fn_body, fvs.items[i]);
        buf_puts(&fn_body, ";\n");
      }
      for (i = 0; i < e->fun_params.len; i++) {
        buf_puts(&fn_body, "LemVal lv_");
        emit_mangled(&fn_body, e->fun_params.items[i]);
        buf_printf(&fn_body, " = lem_args[%luu]; (void)lv_", (unsigned long)i);
        emit_mangled(&fn_body, e->fun_params.items[i]);
        buf_puts(&fn_body, ";\n");
      }
      body_c = emit_expr(&sub_cg, &fn_body, e->a);
      buf_printf(&fn_body, "return %s;\n}\n\n", body_c);
      free(body_c);

      if (shard_clos) {
        cg->all_cgs[best].clos_id = sub_cg.clos_id;
        cg->all_cgs[best].tmp_id = sub_cg.tmp_id;
        if (sub_cg.hoisted.len > 0) buf_put(&cg->all_cgs[best].hoisted, sub_cg.hoisted.data, sub_cg.hoisted.len);
        buf_put(&cg->all_cgs[best].hoisted, fn_body.data, fn_body.len);
      } else {
        cg->clos_id = sub_cg.clos_id;
        cg->tmp_id = sub_cg.tmp_id;
        if (sub_cg.hoisted.len > 0) buf_put(&cg->hoisted, sub_cg.hoisted.data, sub_cg.hoisted.len);
        buf_put(&cg->hoisted, fn_body.data, fn_body.len);
      }
      free(sub_cg.hoisted.data);
      free(fn_body.data);
      for (i = 0; i < sub_cg.scope_vars.len; i++) free(sub_cg.scope_vars.items[i]);
      free(sub_cg.scope_vars.items);

      if (fvs.len == 0) {
        buf_printf(stmts, "LemVal _cl_%lu = lem_mk_clos(%s, 0u, NULL);\n",
                   (unsigned long)tid, cname);
      } else {
        buf_printf(stmts, "LemVal _cle_%lu[%luu];\n", (unsigned long)tid, (unsigned long)fvs.len);
        for (i = 0; i < fvs.len; i++) {
          buf_printf(stmts, "_cle_%lu[%luu] = %slv_",
                     (unsigned long)tid, (unsigned long)i,
                     cg_is_mut_ptr(cg, fvs.items[i]) ? "*" : "");
          emit_mangled(stmts, fvs.items[i]);
          buf_puts(stmts, ";\n");
        }
        buf_printf(stmts, "LemVal _cl_%lu = lem_mk_clos(%s, %luu, _cle_%lu);\n",
                   (unsigned long)tid, cname, (unsigned long)fvs.len, (unsigned long)tid);
      }
      for (i = 0; i < bound.len; i++) free(bound.items[i]);
      free(bound.items);
      for (i = 0; i < fvs.len; i++) free(fvs.items[i]);
      free(fvs.items);

      buf_printf(&res, "_cl_%lu", (unsigned long)tid);
      return res.data;
    }
  }
  return xstrdup("lem_mk_unit()");
}
#else
extern char *qual_expr_name(const Expr *e);
extern char *emit_expr(CodeGen *cg, Buf *stmts, const Expr *e);
#endif

#if !defined(LEM0D_PART) || LEM0D_PART == 8
L0D_API char *emit_expr_call(CodeGen *cg, Buf *stmts, const Expr *e) {
  Buf res;
  size_t i, tid = cg_fresh(cg);
  char *qname = NULL;
  buf_init(&res);
  if (e->kind == EK_METHOD && e->a->kind == EK_VAR && !cg_in_scope(cg, e->a->op)) {
    Buf qb;
    buf_init(&qb);
    buf_printf(&qb, "%s.%s", e->a->op, e->op);
    qname = qb.data;
  } else if (e->kind == EK_CALL) {
    qname = qual_expr_name(e->a);
  }

  if (e->kind == EK_CALL && e->a->kind == EK_SYM_VAR) {
    char *spec_name = make_spec_name(e->a->op);
    const DefDecl *sdd = find_def(spec_name);
    if (sdd) {
      char **arg_cs = (e->nargs > 0) ? (char **)malloc(e->nargs * sizeof(char *)) : NULL;
      for (i = 0; i < e->nargs; i++) {
        if (i < sdd->nparams && sdd->params[i].is_mut) {
          const char *vn = e->args[i]->op;
          Buf pb;
          buf_init(&pb);
          if (cg_is_mut_ptr(cg, vn)) {
            buf_puts(&pb, "lv_");
            emit_mangled(&pb, vn);
          } else {
            buf_puts(&pb, "&lv_");
            emit_mangled(&pb, vn);
          }
          arg_cs[i] = pb.data;
        } else {
          arg_cs[i] = emit_expr(cg, stmts, e->args[i]);
        }
      }
      buf_printf(stmts, "LemVal _mc_%lu = lem_fn_", (unsigned long)tid);
      emit_mangled(stmts, spec_name);
      buf_puts(stmts, "(");
      for (i = 0; i < e->nargs; i++) {
        if (i > 0) buf_puts(stmts, ", ");
        buf_puts(stmts, arg_cs[i]);
        free(arg_cs[i]);
      }
      buf_puts(stmts, ");\n");
      free(arg_cs);
      free(spec_name);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    free(spec_name);
    {
      const DemandFnDecl *df = find_demand_fn(e->a->op);
      char **arg_cs = (e->nargs > 0) ? (char **)malloc(e->nargs * sizeof(char *)) : NULL;
      for (i = 0; i < e->nargs; i++) {
        if (df && i < df->nparams && df->params[i].is_mut) {
          const char *vn = e->args[i]->op;
          Buf pb;
          buf_init(&pb);
          if (cg_is_mut_ptr(cg, vn)) {
            buf_puts(&pb, "lv_");
            emit_mangled(&pb, vn);
          } else {
            buf_puts(&pb, "&lv_");
            emit_mangled(&pb, vn);
          }
          arg_cs[i] = pb.data;
        } else {
          arg_cs[i] = emit_expr(cg, stmts, e->args[i]);
        }
      }
      buf_printf(stmts, "LemVal _mc_%lu = lem_demand_fn_", (unsigned long)tid);
      emit_mangled(stmts, e->a->op);
      buf_puts(stmts, "(");
      for (i = 0; i < e->nargs; i++) {
        if (i > 0) buf_puts(stmts, ", ");
        buf_puts(stmts, arg_cs[i]);
        free(arg_cs[i]);
      }
      buf_puts(stmts, ");\n");
      free(arg_cs);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
  }

  if (e->kind == EK_METHOD && !qname) {
    char *rec_c = emit_expr(cg, stmts, e->a);
    char *a0 = (e->nargs > 0) ? emit_expr(cg, stmts, e->args[0]) : NULL;
    char *a1 = (e->nargs > 1) ? emit_expr(cg, stmts, e->args[1]) : NULL;
    if (strcmp(e->op, "map") == 0) {
      buf_printf(stmts, "LemVal _mc_%lu = lem_list_map(%s, %s);\n", (unsigned long)tid, rec_c, a0);
    } else if (strcmp(e->op, "foldl") == 0) {
      buf_printf(stmts, "LemVal _mc_%lu = lem_list_foldl(%s, %s, %s);\n", (unsigned long)tid, rec_c, a0, a1);
    } else if (strcmp(e->op, "filter") == 0) {
      buf_printf(stmts, "LemVal _mc_%lu = lem_list_filter(%s, %s);\n", (unsigned long)tid, rec_c, a0);
    } else if (strcmp(e->op, "all") == 0) {
      buf_printf(stmts, "LemVal _mc_%lu = lem_list_all(%s, %s);\n", (unsigned long)tid, rec_c, a0);
    } else if (strcmp(e->op, "any") == 0) {
      buf_printf(stmts, "LemVal _mc_%lu = lem_list_any(%s, %s);\n", (unsigned long)tid, rec_c, a0);
    } else if (strcmp(e->op, "slice") == 0) {
      buf_printf(stmts, "LemVal _mc_%lu = lem_list_slice(%s, %s, %s);\n", (unsigned long)tid, rec_c, a0, a1);
    } else {
      fprintf(stderr, "%s:%d: unknown postfix method .%s\n", e->file, e->line, e->op);
      exit(1);
    }
    free(rec_c);
    free(a0);
    free(a1);
    buf_printf(&res, "_mc_%lu", (unsigned long)tid);
    return res.data;
  }

  if (qname) {
    if (strcmp(qname, "some") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_mk_some(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (is_bridge_intrinsic(qname)) {
      int kidx = -1;
      char *spec_name;
      const DefDecl *sdd;
      char **arg_cs;
      size_t out_n = 0u;
      for (i = 0; i < e->nargs; i++) {
        if (e->args[i]->kind == EK_SYM_VAR) { kidx = (int)i; break; }
      }
      if (kidx < 0) {
        fprintf(stderr, "%s:%d: %s requires an @kernel argument\n", e->file, e->line, qname);
        exit(1);
      }
      spec_name = make_spec_name(e->args[kidx]->op);
      sdd = find_def(spec_name);
      if (!sdd) {
        fprintf(stderr, "%s:%d: missing Stage-0 spec fallback def '%s' for %s(..., @%s, ...)\n",
                e->file, e->line, spec_name, qname, e->args[kidx]->op);
        exit(1);
      }
      arg_cs = (e->nargs > 1u) ? (char **)malloc((e->nargs - 1u) * sizeof(char *)) : NULL;
      for (i = 0; i < e->nargs; i++) {
        if ((int)i == kidx) continue;
        arg_cs[out_n++] = emit_expr(cg, stmts, e->args[i]);
      }
      buf_printf(stmts, "LemVal _mc_%lu = lem_fn_", (unsigned long)tid);
      emit_mangled(stmts, spec_name);
      buf_puts(stmts, "(");
      for (i = 0; i < out_n; i++) {
        if (i > 0) buf_puts(stmts, ", ");
        buf_puts(stmts, arg_cs[i]);
        free(arg_cs[i]);
      }
      buf_puts(stmts, ");\n");
      free(arg_cs);
      free(spec_name);
      free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "String.toBytes") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_str_to_bytes(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "String.fromBytes") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_str_from_bytes(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "String.length") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_list_len(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "String.slice") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      char *a2 = emit_expr(cg, stmts, e->args[2]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_str_slice(%s, %s, %s);\n", (unsigned long)tid, a0, a1, a2);
      free(a0); free(a1); free(a2); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "String.byteAt") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_str_byte_at(%s, %s);\n", (unsigned long)tid, a0, a1);
      free(a0); free(a1); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Symbol.ofString") == 0) {
      char *a0;
      if (e->nargs != 1) {
        fprintf(stderr, "%s:%d: Symbol.ofString expects 1 argument\n", e->file, e->line);
        exit(1);
      }
      a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_sym_of_str(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Int.ofNat") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_int_of_nat(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Int.natAbs") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_int_nat_abs(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "List.range") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_list_range(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Set.singleton") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_set_singleton(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Set.ofList") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_set_of_list(%s);\n", (unsigned long)tid, a0);
      free(a0); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Set.insert") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_set_insert(%s, %s);\n", (unsigned long)tid, a0, a1);
      free(a0); free(a1); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Set.union") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_set_union(%s, %s);\n", (unsigned long)tid, a0, a1);
      free(a0); free(a1); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Set.intersect") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_set_intersect(%s, %s);\n", (unsigned long)tid, a0, a1);
      free(a0); free(a1); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Map.lookup") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_map_lookup(%s, %s);\n", (unsigned long)tid, a0, a1);
      free(a0); free(a1); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Map.contains") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_map_contains(%s, %s);\n", (unsigned long)tid, a0, a1);
      free(a0); free(a1); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Map.insert") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      char *a2 = emit_expr(cg, stmts, e->args[2]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_map_insert(%s, %s, %s);\n", (unsigned long)tid, a0, a1, a2);
      free(a0); free(a1); free(a2); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (strcmp(qname, "Map.remove") == 0) {
      char *a0 = emit_expr(cg, stmts, e->args[0]);
      char *a1 = emit_expr(cg, stmts, e->args[1]);
      buf_printf(stmts, "LemVal _mc_%lu = lem_map_remove(%s, %s);\n", (unsigned long)tid, a0, a1);
      free(a0); free(a1); free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (find_enum_var(qname)) {
      if (e->nargs == 0) {
        buf_printf(stmts, "LemVal _mc_%lu = lem_mk_enum(", (unsigned long)tid);
        emit_gsym(stmts, qname);
        buf_puts(stmts, ", 0u, NULL);\n");
      } else {
        buf_printf(stmts, "LemVal _ea_%lu[%luu];\n", (unsigned long)tid, (unsigned long)e->nargs);
        for (i = 0; i < e->nargs; i++) {
          char *ai = emit_expr(cg, stmts, e->args[i]);
          buf_printf(stmts, "_ea_%lu[%luu] = %s;\n", (unsigned long)tid, (unsigned long)i, ai);
          free(ai);
        }
        buf_printf(stmts, "LemVal _mc_%lu = lem_mk_enum(", (unsigned long)tid);
        emit_gsym(stmts, qname);
        buf_printf(stmts, ", %luu, _ea_%lu);\n", (unsigned long)e->nargs, (unsigned long)tid);
      }
      free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (e->kind == EK_METHOD && find_cap_method(e->a->op, e->op)) {
      if (e->nargs == 0) {
        buf_printf(stmts, "LemVal _mc_%lu = lem_cap_call(", (unsigned long)tid);
        emit_gsym(stmts, e->a->op);
        buf_puts(stmts, ", ");
        emit_gsym(stmts, e->op);
        buf_puts(stmts, ", 0u, NULL);\n");
      } else {
        buf_printf(stmts, "LemVal _ca_%lu[%luu];\n", (unsigned long)tid, (unsigned long)e->nargs);
        for (i = 0; i < e->nargs; i++) {
          char *ai = emit_expr(cg, stmts, e->args[i]);
          buf_printf(stmts, "_ca_%lu[%luu] = %s;\n", (unsigned long)tid, (unsigned long)i, ai);
          free(ai);
        }
        buf_printf(stmts, "LemVal _mc_%lu = lem_cap_call(", (unsigned long)tid);
        emit_gsym(stmts, e->a->op);
        buf_puts(stmts, ", ");
        emit_gsym(stmts, e->op);
        buf_printf(stmts, ", %luu, _ca_%lu);\n", (unsigned long)e->nargs, (unsigned long)tid);
      }
      free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    if (!cg_in_scope(cg, qname) && find_def(qname)) {
      const DefDecl *dd = find_def(qname);
      char **arg_cs = (e->nargs > 0) ? (char **)malloc(e->nargs * sizeof(char *)) : NULL;
      for (i = 0; i < e->nargs; i++) {
        if (i < dd->nparams && dd->params[i].is_mut) {
          const char *vn = e->args[i]->op;
          Buf pb;
          buf_init(&pb);
          if (cg_is_mut_ptr(cg, vn)) {
            buf_puts(&pb, "lv_");
            emit_mangled(&pb, vn);
          } else {
            buf_puts(&pb, "&lv_");
            emit_mangled(&pb, vn);
          }
          arg_cs[i] = pb.data;
        } else {
          arg_cs[i] = emit_expr(cg, stmts, e->args[i]);
        }
      }
      buf_printf(stmts, "LemVal _mc_%lu = lem_fn_", (unsigned long)tid);
      emit_mangled(stmts, qname);
      buf_puts(stmts, "(");
      for (i = 0; i < e->nargs; i++) {
        if (i > 0) buf_puts(stmts, ", ");
        buf_puts(stmts, arg_cs[i]);
        free(arg_cs[i]);
      }
      buf_puts(stmts, ");\n");
      free(arg_cs);
      free(qname);
      buf_printf(&res, "_mc_%lu", (unsigned long)tid);
      return res.data;
    }
    free(qname);
  }

  {
    char *fn_c = emit_expr(cg, stmts, e->a);
    if (e->nargs == 0) {
      buf_printf(stmts, "LemVal _mc_%lu = lem_call_clos(%s, 0u, NULL);\n", (unsigned long)tid, fn_c);
    } else {
      buf_printf(stmts, "LemVal _cla_%lu[%luu];\n", (unsigned long)tid, (unsigned long)e->nargs);
      for (i = 0; i < e->nargs; i++) {
        char *ai = emit_expr(cg, stmts, e->args[i]);
        buf_printf(stmts, "_cla_%lu[%luu] = %s;\n", (unsigned long)tid, (unsigned long)i, ai);
        free(ai);
      }
      buf_printf(stmts, "LemVal _mc_%lu = lem_call_clos(%s, %luu, _cla_%lu);\n",
                 (unsigned long)tid, fn_c, (unsigned long)e->nargs, (unsigned long)tid);
    }
    free(fn_c);
    buf_printf(&res, "_mc_%lu", (unsigned long)tid);
    return res.data;
  }
}
#endif /* !LEM0D_PART || LEM0D_PART == 8 */

#if !defined(LEM0D_PART) || LEM0D_PART == 3
static void emit_lval_assign(CodeGen *cg, Buf *stmts, const Stmt *s, const char *rhs_c) {
  int is_ptr = cg_is_mut_ptr(cg, s->var_name);
  if (s->lval_fields.len == 0) {
    if (strcmp(s->assign_op, "+=") == 0) {
      buf_printf(stmts, "%slv_", is_ptr ? "*" : "");
      emit_mangled(stmts, s->var_name);
      buf_printf(stmts, " = lem_int_add(%slv_", is_ptr ? "*" : "");
      emit_mangled(stmts, s->var_name);
      buf_printf(stmts, ", %s);\n", rhs_c);
    } else {
      buf_printf(stmts, "%slv_", is_ptr ? "*" : "");
      emit_mangled(stmts, s->var_name);
      buf_printf(stmts, " = %s;\n", rhs_c);
    }
  } else if (s->lval_fields.len == 1u) {
    buf_printf(stmts, "lem_rec_set_field_mut(%slv_", is_ptr ? "" : "&");
    emit_mangled(stmts, s->var_name);
    buf_puts(stmts, ", ");
    emit_gsym(stmts, s->lval_fields.items[0]);
    buf_printf(stmts, ", %s);\n", rhs_c);
  } else {
    fprintf(stderr, "%s:%d: deep nested field assignment unsupported\n", s->file, s->line);
    exit(1);
  }
}

static int pat_mentions_var(const Pat *pt, const char *v) {
  size_t i;
  if (!pt) return 0;
  if (pt->kind == PK_VAR && strcmp(pt->text, v) == 0) return 1;
  for (i = 0; i < pt->nsubs; i++) {
    if (pat_mentions_var(pt->subs[i], v)) return 1;
  }
  return 0;
}

static int expr_mentions_var_any(const Expr *e, const char *v);
static int stmts_mentions_var_any(Stmt *const *ss, size_t n, const char *v) {
  size_t i;
  for (i = 0; i < n; i++) {
    const Stmt *s = ss[i];
    if (s->var_name && strcmp(s->var_name, v) == 0) return 1;
    if (s->handler_state_var && strcmp(s->handler_state_var, v) == 0) return 1;
    if (s->let_pat && pat_mentions_var(s->let_pat, v)) return 1;
    if (expr_mentions_var_any(s->expr, v) || expr_mentions_var_any(s->expr2, v)) return 1;
    if (stmts_mentions_var_any(s->body, s->nbody, v) ||
        stmts_mentions_var_any(s->else_body, s->nelse, v)) return 1;
  }
  return 0;
}

static int expr_mentions_var_any(const Expr *e, const char *v) {
  size_t i;
  if (!e) return 0;
  if (e->kind == EK_VAR && strcmp(e->op, v) == 0) return 1;
  if (e->kind == EK_FUN && sl_contains(&e->fun_params, v)) return 1;
  if (expr_mentions_var_any(e->a, v) || expr_mentions_var_any(e->b, v) || expr_mentions_var_any(e->c, v)) return 1;
  for (i = 0; i < e->nargs; i++) {
    if (expr_mentions_var_any(e->args[i], v)) return 1;
  }
  for (i = 0; i < e->narms; i++) {
    size_t pi;
    for (pi = 0; pi < e->arms[i].npats; pi++) {
      if (pat_mentions_var(e->arms[i].pats[pi], v)) return 1;
    }
    if (expr_mentions_var_any(e->arms[i].body, v)) return 1;
  }
  return stmts_mentions_var_any(e->stmts, e->nstmts, v);
}

static int pat_shadows_expr(const Pat *pt, const Expr *rhs) {
  size_t i;
  if (!pt) return 0;
  if (pt->kind == PK_VAR && expr_mentions_var_any(rhs, pt->text)) return 1;
  for (i = 0; i < pt->nsubs; i++) {
    if (pat_shadows_expr(pt->subs[i], rhs)) return 1;
  }
  return 0;
}

/* Count uses of `v` inside pure condition `e`. Reject if used inside a loop/closure/block/shadowing,
   or if any enclosing pattern captures a variable mentioned in `rhs`,
   and record whether every use is inside a short-circuit/conditional branch. */
static void count_cond_uses(const Expr *e, const char *v, const Expr *rhs, int in_cond,
                            int *total, int *cond_uses, int *unsafe) {
  size_t i;
  if (!e || *unsafe) return;
  if (e->kind == EK_VAR) {
    if (strcmp(e->op, v) == 0) {
      (*total)++;
      if (in_cond) (*cond_uses)++;
    }
    return;
  }
  if (e->kind == EK_FUN || e->kind == EK_BLOCK) {
    if (expr_mentions_var_any(e, v)) *unsafe = 1;
    return;
  }
  if (e->kind == EK_BINOP &&
      (strcmp(e->op, "∧") == 0 || strcmp(e->op, "∨") == 0 || strcmp(e->op, "→") == 0)) {
    count_cond_uses(e->a, v, rhs, in_cond, total, cond_uses, unsafe);
    count_cond_uses(e->b, v, rhs, 1, total, cond_uses, unsafe);
    return;
  }
  if (e->kind == EK_IF) {
    count_cond_uses(e->a, v, rhs, in_cond, total, cond_uses, unsafe);
    count_cond_uses(e->b, v, rhs, 1, total, cond_uses, unsafe);
    count_cond_uses(e->c, v, rhs, 1, total, cond_uses, unsafe);
    return;
  }
  if (e->kind == EK_MATCH) {
    count_cond_uses(e->a, v, rhs, in_cond, total, cond_uses, unsafe);
    for (i = 0; i < e->narms; i++) {
      size_t pi;
      if (expr_mentions_var_any(e->arms[i].body, v)) {
        for (pi = 0; pi < e->arms[i].npats; pi++) {
          if (pat_mentions_var(e->arms[i].pats[pi], v) ||
              pat_shadows_expr(e->arms[i].pats[pi], rhs)) {
            *unsafe = 1;
            return;
          }
        }
      }
      count_cond_uses(e->arms[i].body, v, rhs, 1, total, cond_uses, unsafe);
    }
    return;
  }
  count_cond_uses(e->a, v, rhs, in_cond, total, cond_uses, unsafe);
  count_cond_uses(e->b, v, rhs, in_cond, total, cond_uses, unsafe);
  count_cond_uses(e->c, v, rhs, in_cond, total, cond_uses, unsafe);
  for (i = 0; i < e->nargs; i++) {
    count_cond_uses(e->args[i], v, rhs, in_cond, total, cond_uses, unsafe);
  }
}

L0D_API void emit_block_into(CodeGen *cg, Buf *stmts, Stmt *const *ss, size_t n, const char *res_var) {
  size_t i;
  for (i = 0; i < n; i++) {
    const Stmt *s = ss[i];
    int is_last = (i + 1u == n);
    /* Sink pure single-use `let` bindings into the immediately following `if` condition
       when their single use lies on a short-circuit/conditional branch. */
    if (s->kind == SK_LET && s->let_pat && s->let_pat->kind == PK_VAR && cg->nlazy == 0u) {
      size_t j = i;
      while (j < n && ss[j]->kind == SK_LET && ss[j]->let_pat && ss[j]->let_pat->kind == PK_VAR) {
        j++;
      }
      if (j < n && ss[j]->kind == SK_EXPR && ss[j]->expr && ss[j]->expr->kind == EK_IF &&
          expr_is_pure(ss[j]->expr->a)) {
        const Expr *ife = ss[j]->expr;
        const char *l_names[16];
        const Expr *l_exprs[16];
        size_t nl = 0u, k;
        int is_sunk[16];
        if (j - i <= 16u) {
          for (k = i; k < j; k++) {
            const char *vn = ss[k]->let_pat->text;
            const Expr *rhs = ss[k]->expr;
            int tot = 0, cu = 0, uns = 0;
            size_t m;
            is_sunk[k - i] = 0;
            if (!expr_is_pure(rhs) || expr_has_return(rhs)) continue;
            /* Must not depend on any earlier sunk variable, be shadowed by later lets,
               or move past any impure/returning intervening let in [k+1..j-1]. */
            for (m = 0; m < nl; m++) {
              if (expr_mentions_var_any(rhs, l_names[m])) { uns = 1; break; }
            }
            for (m = k + 1u; m < j && !uns; m++) {
              const char *mn = ss[m]->let_pat->text;
              if (strcmp(mn, vn) == 0 || expr_mentions_var_any(rhs, mn) ||
                  expr_mentions_var_any(ss[m]->expr, vn) ||
                  !expr_is_pure(ss[m]->expr) || expr_has_return(ss[m]->expr)) {
                uns = 1;
              }
            }
            if (uns) continue;
            /* Must not appear in then/else branches or any statement after ss[j] */
            if (expr_mentions_var_any(ife->b, vn) || expr_mentions_var_any(ife->c, vn) ||
                stmts_mentions_var_any(ss + j + 1u, n - (j + 1u), vn)) {
              continue;
            }
            count_cond_uses(ife->a, vn, rhs, 0, &tot, &cu, &uns);
            if (!uns && tot == 1 && cu == 1) {
              is_sunk[k - i] = 1;
              l_names[nl] = vn;
              l_exprs[nl] = rhs;
              nl++;
            }
          }
          if (nl > 0u) {
            for (k = i; k < j; k++) {
              if (!is_sunk[k - i]) {
                size_t tid = cg_fresh(cg);
                char *rc = emit_expr(cg, stmts, ss[k]->expr);
                char tmpv[64];
                snprintf(tmpv, sizeof(tmpv), "_let_%lu", (unsigned long)tid);
                buf_printf(stmts, "LemVal %s = %s;\n(void)%s;\n", tmpv, rc, tmpv);
                free(rc);
                emit_pat_binds(cg, stmts, ss[k]->let_pat, tmpv);
              }
            }
            {
              size_t tid = cg_fresh(cg);
              char rvar[64];
              char *cc;
              cg->lazy_names = l_names;
              cg->lazy_exprs = l_exprs;
              cg->nlazy = nl;
              cc = emit_expr(cg, stmts, ife->a);
              cg->lazy_names = NULL;
              cg->lazy_exprs = NULL;
              cg->nlazy = 0u;
              snprintf(rvar, sizeof(rvar), "_if_%lu", (unsigned long)tid);
              buf_printf(stmts, "LemVal %s = lem_mk_unit();\nif ((%s).v.b) {\n", rvar, cc);
              free(cc);
              {
                size_t old_sc = cg->scope_vars.len;
                char *tc = emit_expr(cg, stmts, ife->b);
                buf_printf(stmts, "%s = %s;\n}\n", rvar, tc);
                free(tc);
                while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
              }
              if (ife->c) {
                size_t old_sc = cg->scope_vars.len;
                buf_puts(stmts, "else {\n");
                {
                  char *ec = emit_expr(cg, stmts, ife->c);
                  buf_printf(stmts, "%s = %s;\n}\n", rvar, ec);
                  free(ec);
                }
                while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
              }
              if (j + 1u == n && res_var) {
                buf_printf(stmts, "%s = %s;\n", res_var, rvar);
              } else {
                buf_printf(stmts, "(void)%s;\n", rvar);
              }
            }
            i = j;
            continue;
          }
        }
      }
    }
    switch (s->kind) {
      case SK_LET: {
        size_t tid = cg_fresh(cg);
        char *rc = emit_expr(cg, stmts, s->expr);
        char tmpv[64];
        snprintf(tmpv, sizeof(tmpv), "_let_%lu", (unsigned long)tid);
        buf_printf(stmts, "LemVal %s = %s;\n(void)%s;\n", tmpv, rc, tmpv);
        free(rc);
        emit_pat_binds(cg, stmts, s->let_pat, tmpv);
        break;
      }
      case SK_VAR: {
        char *rc = emit_expr(cg, stmts, s->expr);
        buf_puts(stmts, "LemVal lv_");
        emit_mangled(stmts, s->var_name);
        buf_printf(stmts, " = %s;\n(void)lv_", rc);
        emit_mangled(stmts, s->var_name);
        buf_puts(stmts, ";\n");
        free(rc);
        if (!sl_contains(&cg->scope_vars, s->var_name)) sl_push(&cg->scope_vars, s->var_name);
        break;
      }
      case SK_ASSIGN: {
        char *rc = emit_expr(cg, stmts, s->expr);
        emit_lval_assign(cg, stmts, s, rc);
        free(rc);
        break;
      }
      case SK_RETURN: {
        char *rc = emit_expr(cg, stmts, s->expr);
        if (cg->has_with) {
          buf_puts(stmts, "lem_handler_top = _saved_htop;\n");
        }
        buf_printf(stmts, "return %s;\n", rc);
        free(rc);
        break;
      }
      case SK_FOR: {
        size_t tid = cg_fresh(cg);
        size_t old_sc = cg->scope_vars.len;
        if (s->expr->kind == EK_BINOP && strcmp(s->expr->op, "..") == 0) {
          char *lc = emit_expr(cg, stmts, s->expr->a);
          char *hc = emit_expr(cg, stmts, s->expr->b);
          buf_printf(stmts, "{\nuint64_t _flo_%lu = lem_big_to_u64((%s).v.big);\n"
                            "uint64_t _fhi_%lu = lem_big_to_u64((%s).v.big);\n"
                            "uint64_t _fk_%lu;\n"
                            "for (_fk_%lu = _flo_%lu; _fk_%lu < _fhi_%lu; _fk_%lu++) {\n",
                     (unsigned long)tid, lc, (unsigned long)tid, hc,
                     (unsigned long)tid, (unsigned long)tid, (unsigned long)tid,
                     (unsigned long)tid, (unsigned long)tid, (unsigned long)tid);
          free(lc);
          free(hc);
          buf_puts(stmts, "LemVal lv_");
          emit_mangled(stmts, s->var_name);
          buf_printf(stmts, " = lem_mk_u64(_fk_%lu);\n(void)lv_", (unsigned long)tid);
          emit_mangled(stmts, s->var_name);
          buf_puts(stmts, ";\n");
          sl_push(&cg->scope_vars, s->var_name);
          emit_block_into(cg, stmts, s->body, s->nbody, NULL);
          while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
          buf_puts(stmts, "}\n}\n");
          break;
        }
        {
          char *ic = emit_expr(cg, stmts, s->expr);
          buf_printf(stmts, "{\nLemVal _fi_%lu = %s;\nsize_t _fk_%lu;\n"
                            "for (_fk_%lu = 0; _fk_%lu < _fi_%lu.v.seq->len; _fk_%lu++) {\n",
                     (unsigned long)tid, ic, (unsigned long)tid,
                     (unsigned long)tid, (unsigned long)tid, (unsigned long)tid, (unsigned long)tid);
          free(ic);
          buf_puts(stmts, "LemVal lv_");
          emit_mangled(stmts, s->var_name);
          buf_printf(stmts, " = _fi_%lu.v.seq->items[_fk_%lu];\n(void)lv_",
                     (unsigned long)tid, (unsigned long)tid);
          emit_mangled(stmts, s->var_name);
          buf_puts(stmts, ";\n");
          sl_push(&cg->scope_vars, s->var_name);
          emit_block_into(cg, stmts, s->body, s->nbody, NULL);
          while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
          buf_puts(stmts, "}\n}\n");
          break;
        }
      }
      case SK_WITH: {
        size_t tid = cg_fresh(cg);
        size_t old_sc = cg->scope_vars.len;
        const HandlerDecl *hd = find_handler(s->handler_name);
        if (!hd) {
          fprintf(stderr, "%s:%d: unknown handler @%s\n", s->file, s->line, s->handler_name);
          exit(1);
        }
        buf_printf(stmts, "{\nLemHandlerFrame _hf_%lu;\n_hf_%lu.cap_sym = ",
                   (unsigned long)tid, (unsigned long)tid);
        emit_gsym(stmts, hd->cap_name);
        buf_printf(stmts, ";\n_hf_%lu.state = %slv_",
                   (unsigned long)tid, cg_is_mut_ptr(cg, s->handler_state_var) ? "" : "&");
        emit_mangled(stmts, s->handler_state_var);
        buf_printf(stmts, ";\n_hf_%lu.dispatch = lem_handler_", (unsigned long)tid);
        emit_mangled(stmts, hd->name);
        buf_printf(stmts, ";\n_hf_%lu.prev = lem_handler_top;\nlem_handler_top = &_hf_%lu;\n",
                   (unsigned long)tid, (unsigned long)tid);
        emit_block_into(cg, stmts, s->body, s->nbody, NULL);
        while (cg->scope_vars.len > old_sc) free(cg->scope_vars.items[--cg->scope_vars.len]);
        buf_printf(stmts, "lem_handler_top = _hf_%lu.prev;\n}\n", (unsigned long)tid);
        break;
      }
      case SK_IF:
      case SK_EXPR: {
        char *ec = emit_expr(cg, stmts, s->expr);
        if (is_last && res_var) {
          buf_printf(stmts, "%s = %s;\n", res_var, ec);
        } else {
          buf_printf(stmts, "(void)%s;\n", ec);
        }
        free(ec);
        break;
      }
    }
  }
}

L0D_API int stmts_use_with(Stmt *const *ss, size_t n) {
  size_t i;
  for (i = 0; i < n; i++) {
    if (ss[i]->kind == SK_WITH) return 1;
    if (stmts_use_with(ss[i]->body, ss[i]->nbody)) return 1;
  }
  return 0;
}

L0D_API size_t expr_weight(const Expr *e);
L0D_API size_t stmts_weight(Stmt *const *ss, size_t n) {
  size_t i, w = 1u;
  for (i = 0; i < n; i++) {
    w += 2u + expr_weight(ss[i]->expr) + expr_weight(ss[i]->expr2);
    w += stmts_weight(ss[i]->body, ss[i]->nbody);
    w += stmts_weight(ss[i]->else_body, ss[i]->nelse);
  }
  return w;
}

L0D_API size_t expr_weight(const Expr *e) {
  size_t i, w = 1u;
  if (!e) return 0u;
  if (e->kind == EK_STR) w += e->string_length / 32u;
  w += expr_weight(e->a) + expr_weight(e->b) + expr_weight(e->c);
  for (i = 0; i < e->nargs; i++) w += expr_weight(e->args[i]);
  for (i = 0; i < e->narms; i++) w += 2u + expr_weight(e->arms[i].body);
  w += stmts_weight(e->stmts, e->nstmts);
  return w;
}
#endif

#if !defined(LEM0D_PART) || LEM0D_PART == 4
L0D_API void emit_header_c99(Buf *hdr) {
  size_t i, j;
  buf_puts(hdr, "/* Generated by lemmy0d from lemmyi demand files — ISO C99 */\n");
  buf_puts(hdr, "#ifndef LEMMYI_GEN_H\n#define LEMMYI_GEN_H\n\n");
  buf_puts(hdr, "#include \"bootstrap/lemmy0d_rt.h\"\n\n");
  buf_puts(hdr, "extern uint32_t lem_gsym[];\n");
  buf_puts(hdr, "extern int lem_gsym_ready;\n");
  buf_puts(hdr, "void lem_init_gsyms(void);\n\n");

  for (i = 0; i < g_ndefs; i++) {
    if (strcmp(g_defs[i].name, "replay_search") == 0) {
      buf_puts(hdr, "#define LEM_HAS_REPLAY_CONTRACT 1\n\n");
      break;
    }
  }

  for (i = 0; i < g_nhandlers; i++) {
    buf_puts(hdr, "LemVal lem_handler_");
    emit_mangled(hdr, g_handlers[i].name);
    buf_puts(hdr, "(LemVal *state, uint32_t method_sym, size_t nargs, const LemVal *args);\n");
  }

  for (i = 0; i < g_ndefs; i++) {
    const DefDecl *dd = &g_defs[i];
    buf_puts(hdr, "LemVal lem_fn_");
    emit_mangled(hdr, dd->name);
    buf_puts(hdr, "(");
    if (dd->nparams == 0) {
      buf_puts(hdr, "void");
    } else {
      for (j = 0; j < dd->nparams; j++) {
        if (j > 0) buf_puts(hdr, ", ");
        buf_printf(hdr, "LemVal %slv_", dd->params[j].is_mut ? "*" : "");
        emit_mangled(hdr, dd->params[j].name);
      }
    }
    buf_puts(hdr, ");\n");
  }

  for (i = 0; i < g_ndemand_fns; i++) {
    const DemandFnDecl *df = &g_demand_fns[i];
    buf_puts(hdr, "LemVal lem_demand_fn_");
    emit_mangled(hdr, df->sym_name);
    buf_puts(hdr, "(");
    if (df->nparams == 0) {
      buf_puts(hdr, "void");
    } else {
      for (j = 0; j < df->nparams; j++) {
        if (j > 0) buf_puts(hdr, ", ");
        buf_printf(hdr, "LemVal %slv_", df->params[j].is_mut ? "*" : "");
        emit_mangled(hdr, df->params[j].name);
      }
    }
    buf_puts(hdr, ");\n");
  }

  buf_puts(hdr, "\nextern const LemDemandProp lem_demand_props[];\n");
  buf_puts(hdr, "extern const size_t lem_ndemand_props;\n\n");
}

L0D_API void emit_one_handler(CodeGen *cg, Buf *funcs, size_t i) {
  const HandlerDecl *hd = &g_handlers[i];
  size_t j;
  buf_puts(funcs, "LemVal lem_handler_");
  emit_mangled(funcs, hd->name);
  buf_puts(funcs, "(LemVal *lv_");
  emit_mangled(funcs, hd->state_var);
  buf_puts(funcs, ", uint32_t method_sym, size_t nargs, const LemVal *args) {\n");
  buf_puts(funcs, "if (!lem_gsym_ready) lem_init_gsyms();\n");
  buf_puts(funcs, "(void)nargs; (void)args; (void)lv_");
  emit_mangled(funcs, hd->state_var);
  buf_puts(funcs, ";\n");
  for (j = 0; j < hd->nmethods; j++) {
    const HandlerMethod *hm = &hd->methods[j];
    size_t k;
    cg->scope_vars.len = 0;
    cg->mut_ptr_vars.len = 0;
    cg->has_with = 0;
    sl_push(&cg->mut_ptr_vars, hd->state_var);
    buf_printf(funcs, "%sif (method_sym == ", (j == 0) ? "" : "else ");
    emit_gsym(funcs, hm->name);
    buf_puts(funcs, ") {\nLemVal _hret = lem_mk_unit();\n");
    for (k = 0; k < hm->nparams; k++) {
      buf_puts(funcs, "LemVal lv_");
      emit_mangled(funcs, hm->params[k].name);
      buf_printf(funcs, " = args[%luu]; (void)lv_", (unsigned long)k);
      emit_mangled(funcs, hm->params[k].name);
      buf_puts(funcs, ";\n");
      sl_push(&cg->scope_vars, hm->params[k].name);
    }
    emit_block_into(cg, funcs, hm->body, hm->nbody, "_hret");
    buf_puts(funcs, "return _hret;\n}\n");
    for (k = 0; k < cg->scope_vars.len; k++) free(cg->scope_vars.items[k]);
    for (k = 0; k < cg->mut_ptr_vars.len; k++) free(cg->mut_ptr_vars.items[k]);
  }
  buf_puts(funcs, "fprintf(stderr, \"lemmy0: unknown handler method %s\\n\", lem_sym_str(method_sym));\nexit(2);\n}\n\n");
}

static int expr_is_pure_nat_self_rec(const Expr *e, const char *fn_name, int *saw_rec) {
  size_t i;
  if (!e) return 1;
  switch (e->kind) {
    case EK_INT:
    case EK_VAR:
      return 1;
    case EK_UNOP:
      return expr_is_pure_nat_self_rec(e->a, fn_name, saw_rec);
    case EK_BINOP:
      return expr_is_pure_nat_self_rec(e->a, fn_name, saw_rec) &&
             expr_is_pure_nat_self_rec(e->b, fn_name, saw_rec);
    case EK_IF:
      return expr_is_pure_nat_self_rec(e->a, fn_name, saw_rec) &&
             expr_is_pure_nat_self_rec(e->b, fn_name, saw_rec) &&
             expr_is_pure_nat_self_rec(e->c, fn_name, saw_rec);
    case EK_CALL:
      if (!e->a || e->a->kind != EK_VAR || strcmp(e->a->op, fn_name) != 0) return 0;
      *saw_rec = 1;
      for (i = 0; i < e->nargs; i++) {
        if (!expr_is_pure_nat_self_rec(e->args[i], fn_name, saw_rec)) return 0;
      }
      return 1;
    default:
      return 0;
  }
}

L0D_API void emit_one_def(CodeGen *cg, Buf *funcs, size_t i) {
  const DefDecl *dd = &g_defs[i];
  size_t j, k;
  int memo_nat = 0;
  int memo2 = (g_def_memo2 && g_def_memo2[i]) ? 1 : 0;
  uint8_t scan_kind = g_def_scan_kind ? g_def_scan_kind[i] : 0u;
  int use_wrapper = memo2 || (scan_kind != 0u);
  cg->scope_vars.len = 0;
  cg->mut_ptr_vars.len = 0;
  cg->has_with = stmts_use_with(dd->body, dd->nbody);

  if (!use_wrapper && dd->nparams == 1u && !dd->params[0].is_mut && dd->params[0].type_str &&
      strcmp(dd->params[0].type_str, "Nat") == 0 && !cg->has_with &&
      dd->nbody == 1u && dd->body[0]->kind == SK_EXPR) {
    int saw_rec = 0;
    if (expr_is_pure_nat_self_rec(dd->body[0]->expr, dd->name, &saw_rec) && saw_rec) {
      memo_nat = 1;
    }
  }

  buf_puts(funcs, use_wrapper ? "static LemVal lem_fn_impl_" : "LemVal lem_fn_");
  emit_mangled(funcs, dd->name);
  buf_puts(funcs, "(");
  if (dd->nparams == 0) {
    buf_puts(funcs, "void");
  } else {
    for (j = 0; j < dd->nparams; j++) {
      if (j > 0) buf_puts(funcs, ", ");
      buf_printf(funcs, "LemVal %slv_", dd->params[j].is_mut ? "*" : "");
      emit_mangled(funcs, dd->params[j].name);
      if (dd->params[j].is_mut) sl_push(&cg->mut_ptr_vars, dd->params[j].name);
      else sl_push(&cg->scope_vars, dd->params[j].name);
    }
  }
  buf_puts(funcs, ") {\nLemVal _fn_ret = lem_mk_unit();\n");
  if (memo_nat) {
    buf_puts(funcs, "static LemBig *_memo[257];\nuint64_t _mk = UINT64_MAX;\n");
    buf_puts(funcs, "if (lv_"); emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".tag == LEM_INT && lv_"); emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.big->sign >= 0 && lv_"); emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.big->len <= 1u) {\n  uint64_t _mv = lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.big->len ? (uint64_t)lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.big->limbs[0] : 0ULL;\n  if (_mv <= 256u) { _mk = _mv; if (_memo[_mk]) return lem_mk_big(_memo[_mk]); }\n}\n");
  }
  buf_puts(funcs, "if (!lem_gsym_ready) lem_init_gsyms();\n");
  if (cg->has_with) {
    buf_puts(funcs, "LemHandlerFrame *_saved_htop = lem_handler_top;\n");
  }
  for (j = 0; j < dd->nparams; j++) {
    buf_puts(funcs, "(void)lv_");
    emit_mangled(funcs, dd->params[j].name);
    buf_puts(funcs, ";\n");
  }
  emit_block_into(cg, funcs, dd->body, dd->nbody, "_fn_ret");
  if (cg->has_with) {
    buf_puts(funcs, "lem_handler_top = _saved_htop;\n");
  }
  if (memo_nat) {
    buf_puts(funcs, "if (_mk <= 256u && _fn_ret.tag == LEM_INT && !_memo[_mk]) _memo[_mk] = lem_big_persist(_fn_ret.v.big);\n");
  }
  buf_puts(funcs, "return _fn_ret;\n}\n\n");

  if (memo2) {
    buf_puts(funcs, "LemVal lem_fn_");
    emit_mangled(funcs, dd->name);
    buf_puts(funcs, "(LemVal lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", LemVal lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ") {\nstatic LemMemo2 _memo2;\nLemVal _cached;\n");
    buf_puts(funcs, "if (!lem_gsym_ready) lem_init_gsyms();\n");
    buf_puts(funcs, "if (lem_memo2_get(&_memo2, lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ", &_cached)) return _cached;\n{\nLemVal _res = lem_fn_impl_");
    emit_mangled(funcs, dd->name);
    buf_puts(funcs, "(lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ");\nlem_memo2_put(&_memo2, lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ", _res);\nreturn _res;\n}\n}\n\n");
  } else if (scan_kind == 1u) {
    buf_puts(funcs, "LemVal lem_fn_");
    emit_mangled(funcs, dd->name);
    buf_puts(funcs, "(LemVal lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", LemVal lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ") {\nstatic LemScanCache _sc;\n");
    buf_puts(funcs, "if (!lem_gsym_ready) lem_init_gsyms();\n");
    buf_puts(funcs, "if (lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".tag == LEM_LIST && lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ".tag == LEM_INT && lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ".v.big->sign >= 0 && lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ".v.big->len <= 2u) {\n  uint64_t _q = lem_big_to_u64(lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ".v.big);\n  if (_sc.epoch == lem_arena_epoch && _sc.seq == lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.seq && _q >= _sc.lo && _q <= _sc.hi) return _sc.res;\n  {\n    LemVal _r = lem_fn_impl_");
    emit_mangled(funcs, dd->name);
    buf_puts(funcs, "(lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ");\n    if (_r.tag == LEM_ENUM && _r.v.en->nargs == 0u) {\n"
                    "      _sc.epoch = lem_arena_epoch; _sc.seq = lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.seq;\n      _sc.lo = _q; _sc.hi = UINT64_MAX; _sc.res = _r;\n"
                    "    } else if (_r.tag == LEM_ENUM && _r.v.en->nargs == 1u && "
                    "_r.v.en->args[0].tag == LEM_INT && _r.v.en->args[0].v.big->sign >= 0 && "
                    "_r.v.en->args[0].v.big->len <= 2u) {\n"
                    "      uint64_t _ans = lem_big_to_u64(_r.v.en->args[0].v.big);\n"
                    "      if (_ans >= _q) {\n"
                    "        _sc.epoch = lem_arena_epoch; _sc.seq = lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.seq;\n        _sc.lo = _q; _sc.hi = _ans; _sc.res = _r;\n"
                    "      }\n    }\n    return _r;\n  }\n}\nreturn lem_fn_impl_");
    emit_mangled(funcs, dd->name);
    buf_puts(funcs, "(lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ");\n}\n\n");
  } else if (scan_kind == 2u) {
    const Expr *pred = dd->body[0]->expr->a->b;
    buf_puts(funcs, "LemVal lem_fn_");
    emit_mangled(funcs, dd->name);
    buf_puts(funcs, "(LemVal lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", LemVal lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ") {\nstatic LemScanCache _sc;\n");
    buf_puts(funcs, "if (!lem_gsym_ready) lem_init_gsyms();\n");
    buf_puts(funcs, "if (lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".tag == LEM_LIST && lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ".tag == LEM_INT && lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ".v.big->sign >= 0 && lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ".v.big->len <= 2u) {\n  uint64_t _q = lem_big_to_u64(lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ".v.big);\n  if (_sc.epoch == lem_arena_epoch && _sc.seq == lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.seq && _q >= _sc.lo && _q <= _sc.hi) return _sc.res;\n"
                    "  {\n    uint64_t _cur = _q;\n    uint64_t _len = (uint64_t)lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.seq->len;\n    while (_cur < _len) {\n      lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, " = lem_mk_u64(_cur);\n");
    {
      char *pc = emit_expr(cg, funcs, pred);
      buf_printf(funcs, "      if (!(%s).v.b) break;\n", pc);
      free(pc);
    }
    buf_puts(funcs, "      _cur++;\n    }\n    {\n      LemVal _res = lem_mk_u64(_cur);\n"
                    "      _sc.epoch = lem_arena_epoch; _sc.seq = lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ".v.seq;\n      _sc.lo = _q; _sc.hi = _cur; _sc.res = _res;\n"
                    "      return _res;\n    }\n  }\n}\nreturn lem_fn_impl_");
    emit_mangled(funcs, dd->name);
    buf_puts(funcs, "(lv_");
    emit_mangled(funcs, dd->params[0].name);
    buf_puts(funcs, ", lv_");
    emit_mangled(funcs, dd->params[1].name);
    buf_puts(funcs, ");\n}\n\n");
  }

  for (k = 0; k < cg->scope_vars.len; k++) free(cg->scope_vars.items[k]);
  for (k = 0; k < cg->mut_ptr_vars.len; k++) free(cg->mut_ptr_vars.items[k]);
}

L0D_API void emit_one_demand_fn(Buf *funcs, size_t i) {
  const DemandFnDecl *df = &g_demand_fns[i];
  size_t j;
  if (!df->target_name) return;
  buf_puts(funcs, "LemVal lem_demand_fn_");
  emit_mangled(funcs, df->sym_name);
  buf_puts(funcs, "(");
  if (df->nparams == 0) {
    buf_puts(funcs, "void");
  } else {
    for (j = 0; j < df->nparams; j++) {
      if (j > 0) buf_puts(funcs, ", ");
      buf_printf(funcs, "LemVal %slv_", df->params[j].is_mut ? "*" : "");
      emit_mangled(funcs, df->params[j].name);
    }
  }
  buf_puts(funcs, ") {\nreturn lem_fn_");
  emit_mangled(funcs, df->target_name);
  buf_puts(funcs, "(");
  for (j = 0; j < df->nparams; j++) {
    if (j > 0) buf_puts(funcs, ", ");
    buf_puts(funcs, "lv_");
    emit_mangled(funcs, df->params[j].name);
  }
  buf_puts(funcs, ");\n}\n\n");
}

L0D_API void emit_one_demand_prop(CodeGen *cg, Buf *funcs, size_t i, int exported) {
  DemandPropDecl *dp = &g_demand_props[i];
  const char *stor = exported ? "" : "static ";
  size_t j, k;
  infer_expr_types(dp, dp->prop);
  infer_expr_types(dp, dp->guard);

  cg->scope_vars.len = 0;
  cg->mut_ptr_vars.len = 0;
  cg->has_with = 0;
  buf_printf(funcs, "%sint lem_dprop_guard_%lu(const LemVal *vars) {\n(void)vars;\n",
             stor, (unsigned long)i);
  if (!dp->guard || dp->bound_pat != NULL) {
    buf_puts(funcs, "return 1;\n}\n\n");
  } else {
    char *gc;
    buf_puts(funcs, "if (!lem_gsym_ready) lem_init_gsyms();\n");
    for (j = 0; j < dp->var_names.len; j++) {
      buf_puts(funcs, "LemVal lv_");
      emit_mangled(funcs, dp->var_names.items[j]);
      buf_printf(funcs, " = vars[%luu]; (void)lv_", (unsigned long)j);
      emit_mangled(funcs, dp->var_names.items[j]);
      buf_puts(funcs, ";\n");
      sl_push(&cg->scope_vars, dp->var_names.items[j]);
    }
    gc = emit_expr(cg, funcs, dp->guard);
    buf_printf(funcs, "return (%s).v.b;\n}\n\n", gc);
    free(gc);
    for (k = 0; k < cg->scope_vars.len; k++) free(cg->scope_vars.items[k]);
  }

  cg->scope_vars.len = 0;
  cg->mut_ptr_vars.len = 0;
  cg->has_with = 0;
  buf_printf(funcs, "%sint lem_dprop_body_%lu(const LemVal *vars) {\n(void)vars;\n",
             stor, (unsigned long)i);
  buf_puts(funcs, "if (!lem_gsym_ready) lem_init_gsyms();\n");
  for (j = 0; j < dp->var_names.len; j++) {
    buf_puts(funcs, "LemVal lv_");
    emit_mangled(funcs, dp->var_names.items[j]);
    buf_printf(funcs, " = vars[%luu]; (void)lv_", (unsigned long)j);
    emit_mangled(funcs, dp->var_names.items[j]);
    buf_puts(funcs, ";\n");
    sl_push(&cg->scope_vars, dp->var_names.items[j]);
  }
  if (dp->bound_pat != NULL) {
    char *dom_c = emit_expr(cg, funcs, dp->bound_domain);
    buf_printf(funcs, "LemVal _dom = %s;\nsize_t _di;\n", dom_c);
    free(dom_c);
    buf_puts(funcs, "for (_di = 0u; _di < _dom.v.seq->len; _di++) {\nLemVal _it = _dom.v.seq->items[_di];\nif (");
    emit_pat_cond(funcs, dp->bound_pat, "_it");
    buf_puts(funcs, ") {\n");
    emit_pat_binds(cg, funcs, dp->bound_pat, "_it");
    if (dp->guard) {
      char *gc = emit_expr(cg, funcs, dp->guard);
      buf_printf(funcs, "if ((%s).v.b) {\n", gc);
      free(gc);
    }
    {
      char *bc = emit_expr(cg, funcs, dp->prop);
      if (dp->is_exists) {
        buf_printf(funcs, "if ((%s).v.b) return 1;\n", bc);
      } else {
        buf_printf(funcs, "if (!(%s).v.b) {\nfprintf(stderr, \"  (bounded element #%%lu failed at %s:%d)\\n\", (unsigned long)_di);\nreturn 0;\n}\n",
                   bc, dp->file, dp->line);
      }
      free(bc);
    }
    if (dp->guard) buf_puts(funcs, "}\n");
    buf_puts(funcs, "}\n}\n");
    buf_printf(funcs, "return %d;\n}\n\n", dp->is_exists ? 0 : 1);
  } else {
    char *bc = emit_expr(cg, funcs, dp->prop);
    buf_printf(funcs, "return (%s).v.b;\n}\n\n", bc);
    free(bc);
  }
  for (k = 0; k < cg->scope_vars.len; k++) free(cg->scope_vars.items[k]);

  if (dp->var_names.len > 0) {
    buf_printf(funcs, "%sconst char *const lem_dprop_vnames_%lu[] = { ", stor, (unsigned long)i);
    for (j = 0; j < dp->var_names.len; j++) {
      if (j > 0) buf_puts(funcs, ", ");
      emit_c_str(funcs, dp->var_names.items[j]);
    }
    buf_puts(funcs, " };\n");
    buf_printf(funcs, "%sconst char *const lem_dprop_vtypes_%lu[] = { ", stor, (unsigned long)i);
    for (j = 0; j < dp->var_types.len; j++) {
      if (j > 0) buf_puts(funcs, ", ");
      emit_c_str(funcs, dp->var_types.items[j]);
    }
    buf_puts(funcs, " };\n\n");
  }
}

L0D_API void emit_gsym_table(Buf *out) {
  size_t i;
  if (g_ngsyms == 0) {
    buf_puts(out, "uint32_t lem_gsym[1] = { 0u };\nint lem_gsym_ready = 1;\nvoid lem_init_gsyms(void) {}\n\n");
    return;
  }
  buf_printf(out, "static const char *const lem_gsym_names[%luu] = {\n", (unsigned long)g_ngsyms);
  for (i = 0; i < g_ngsyms; i++) {
    buf_puts(out, "  ");
    emit_c_str(out, g_gsyms[i]);
    buf_puts(out, ",\n");
  }
  buf_printf(out, "};\nuint32_t lem_gsym[%luu];\nint lem_gsym_ready = 0;\n", (unsigned long)g_ngsyms);
  buf_printf(out, "void lem_init_gsyms(void) {\n  size_t i;\n  if (lem_gsym_ready) return;\n"
                  "  for (i = 0u; i < %luu; i++) lem_gsym[i] = lem_intern_sym(lem_gsym_names[i]);\n"
                  "  lem_gsym_ready = 1;\n}\n\n", (unsigned long)g_ngsyms);
}

L0D_API void emit_demand_props_table(Buf *out, int extern_decls) {
  size_t i;
  if (extern_decls) {
    for (i = 0; i < g_ndemand_props; i++) {
      const DemandPropDecl *dp = &g_demand_props[i];
      buf_printf(out, "extern int lem_dprop_guard_%lu(const LemVal *vars);\n", (unsigned long)i);
      buf_printf(out, "extern int lem_dprop_body_%lu(const LemVal *vars);\n", (unsigned long)i);
      if (dp->var_names.len > 0) {
        buf_printf(out, "extern const char *const lem_dprop_vnames_%lu[];\n", (unsigned long)i);
        buf_printf(out, "extern const char *const lem_dprop_vtypes_%lu[];\n", (unsigned long)i);
      }
    }
  }
  buf_puts(out, "const LemDemandProp lem_demand_props[] = {\n");
  for (i = 0; i < g_ndemand_props; i++) {
    const DemandPropDecl *dp = &g_demand_props[i];
    buf_puts(out, "  { ");
    emit_c_str(out, dp->file);
    buf_printf(out, ", %d, %d, %luu, ", dp->line, dp->is_exists, (unsigned long)dp->var_names.len);
    if (dp->var_names.len > 0) {
      buf_printf(out, "lem_dprop_vnames_%lu, lem_dprop_vtypes_%lu, ", (unsigned long)i, (unsigned long)i);
    } else {
      buf_puts(out, "NULL, NULL, ");
    }
    buf_printf(out, "lem_dprop_guard_%lu, lem_dprop_body_%lu },\n", (unsigned long)i, (unsigned long)i);
  }
  buf_puts(out, "  { NULL, 0, 0, 0u, NULL, NULL, NULL, NULL }\n};\n");
  buf_printf(out, "const size_t lem_ndemand_props = %luu;\n", (unsigned long)g_ndemand_props);
}

L0D_API void emit_all_c99(Buf *hdr, Buf *src, const char *hdr_inc) {
  size_t i, clos_seq = 0u;
  CodeGen cg;
  Buf funcs;
  memset(&cg, 0, sizeof(cg));
  cg.clos_seq = &clos_seq;
  buf_init(&cg.hoisted);
  buf_init(&funcs);

  emit_header_c99(hdr);
  buf_puts(hdr, "#endif /* LEMMYI_GEN_H */\n");
  for (i = 0; i < g_nhandlers; i++) emit_one_handler(&cg, &funcs, i);
  for (i = 0; i < g_ndefs; i++) emit_one_def(&cg, &funcs, i);
  for (i = 0; i < g_ndemand_fns; i++) emit_one_demand_fn(&funcs, i);
  for (i = 0; i < g_ndemand_props; i++) emit_one_demand_prop(&cg, &funcs, i, 0);
  emit_demand_props_table(&funcs, 0);

  buf_puts(src, "/* Generated by lemmy0d from lemmyi demand files — ISO C99 */\n");
  buf_printf(src, "#include \"%s\"\n\n", hdr_inc);
  emit_gsym_table(src);
  if (cg.hoisted.len > 0) buf_put(src, cg.hoisted.data, cg.hoisted.len);
  buf_put(src, funcs.data, funcs.len);

  free(cg.hoisted.data);
  free(funcs.data);
  free(cg.scope_vars.items);
  free(cg.mut_ptr_vars.items);
}
#elif LEM0D_PART == 10
extern void emit_header_c99(Buf *hdr);
extern void emit_one_handler(CodeGen *cg, Buf *funcs, size_t i);
extern void emit_one_def(CodeGen *cg, Buf *funcs, size_t i);
extern void emit_one_demand_fn(Buf *funcs, size_t i);
extern void emit_one_demand_prop(CodeGen *cg, Buf *funcs, size_t i, int exported);
extern void emit_gsym_table(Buf *src);
extern void emit_demand_props_table(Buf *out, int sharded);
extern void emit_all_c99(Buf *hdr, Buf *src, const char *hdr_inc);
#endif /* !LEM0D_PART || LEM0D_PART == 4 */

#if !defined(LEM0D_PART) || LEM0D_PART == 10
typedef struct ShardItem {
  int kind; /* 0=handler, 1=def, 2=demand_fn, 3=demand_prop */
  size_t idx;
  size_t weight;
} ShardItem;

static int cmp_shard_item_desc(const void *a, const void *b) {
  const ShardItem *ia = (const ShardItem *)a;
  const ShardItem *ib = (const ShardItem *)b;
  if (ia->weight != ib->weight) return (ia->weight > ib->weight) ? -1 : 1;
  if (ia->kind != ib->kind) return (ia->kind < ib->kind) ? -1 : 1;
  return (ia->idx < ib->idx) ? -1 : (ia->idx > ib->idx ? 1 : 0);
}

static void collect_expr_def_refs(const Expr *e, uint8_t *keep, size_t *queue, size_t *qtail);

static void mark_def_name(const char *name, uint8_t *keep, size_t *queue, size_t *qtail) {
  if (!name || !g_ht_defs.slots) return;
  {
    size_t pos = (size_t)str_hash64(name) & (g_ht_defs.cap - 1u);
    while (g_ht_defs.slots[pos]) {
      size_t idx = g_ht_defs.slots[pos] - 1u;
      if (strcmp(g_defs[idx].name, name) == 0) {
        if (!keep[idx]) {
          keep[idx] = 1u;
          queue[(*qtail)++] = idx;
        }
        return;
      }
      pos = (pos + 1u) & (g_ht_defs.cap - 1u);
    }
  }
}

static void collect_stmts_def_refs(Stmt *const *ss, size_t n, uint8_t *keep, size_t *queue, size_t *qtail) {
  size_t i;
  for (i = 0; i < n; i++) {
    collect_expr_def_refs(ss[i]->expr, keep, queue, qtail);
    collect_expr_def_refs(ss[i]->expr2, keep, queue, qtail);
    collect_stmts_def_refs(ss[i]->body, ss[i]->nbody, keep, queue, qtail);
    collect_stmts_def_refs(ss[i]->else_body, ss[i]->nelse, keep, queue, qtail);
  }
}

static void collect_expr_def_refs(const Expr *e, uint8_t *keep, size_t *queue, size_t *qtail) {
  size_t i;
  if (!e) return;
  if (e->kind == EK_VAR) mark_def_name(e->op, keep, queue, qtail);
  if (e->kind == EK_SYM_VAR) {
    char *sn = make_spec_name(e->op);
    mark_def_name(sn, keep, queue, qtail);
    free(sn);
  }
  collect_expr_def_refs(e->a, keep, queue, qtail);
  collect_expr_def_refs(e->b, keep, queue, qtail);
  collect_expr_def_refs(e->c, keep, queue, qtail);
  for (i = 0; i < e->nargs; i++) collect_expr_def_refs(e->args[i], keep, queue, qtail);
  for (i = 0; i < e->narms; i++) collect_expr_def_refs(e->arms[i].body, keep, queue, qtail);
  collect_stmts_def_refs(e->stmts, e->nstmts, keep, queue, qtail);
}

static uint8_t *compute_reachable_defs(const char *roots_csv) {
  uint8_t *keep = (uint8_t *)calloc(g_ndefs ? g_ndefs : 1u, 1u);
  size_t *queue = (size_t *)malloc((g_ndefs ? g_ndefs : 1u) * sizeof(size_t));
  size_t qhead = 0u, qtail = 0u;
  const char *p = roots_csv;
  if (!keep || !queue) exit(2);
  while (*p) {
    const char *st = p;
    char *tok;
    while (*p && *p != ',') p++;
    if (p > st) {
      tok = xstrndup(st, (size_t)(p - st));
      mark_def_name(tok, keep, queue, &qtail);
      free(tok);
    }
    if (*p == ',') p++;
  }
  while (qhead < qtail) {
    size_t idx = queue[qhead++];
    collect_stmts_def_refs(g_defs[idx].body, g_defs[idx].nbody, keep, queue, &qtail);
  }
  free(queue);
  return keep;
}

#if defined(__unix__) || defined(__APPLE__)
static void l0d_argv_push(char ***av, size_t *ac, size_t *cap, const char *s) {
  if (*ac + 2u > *cap) {
    *cap = *cap ? *cap * 2u : 64u;
    *av = (char **)realloc(*av, *cap * sizeof(char *));
    if (!*av) exit(2);
  }
  (*av)[(*ac)++] = xstrdup(s);
  (*av)[*ac] = NULL;
}

static void l0d_argv_push_words(char ***av, size_t *ac, size_t *cap, const char *str) {
  const char *p = str;
  if (!p) return;
  while (*p) {
    const char *st;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') p++;
    if (!*p) break;
    st = p;
    while (*p && *p != ' ' && *p != '\t' && *p != '\n' && *p != '\r') p++;
    if (*ac + 2u > *cap) {
      *cap = *cap ? *cap * 2u : 64u;
      *av = (char **)realloc(*av, *cap * sizeof(char *));
      if (!*av) exit(2);
    }
    (*av)[(*ac)++] = xstrndup(st, (size_t)(p - st));
    (*av)[*ac] = NULL;
  }
}

static pid_t l0d_spawn_cc(const char *cc, const char *cflags, const char *cpath, const char *opath) {
  pid_t pid = fork();
  if (pid == 0) {
    char **av = NULL;
    size_t ac = 0u, cap = 0u;
    l0d_argv_push_words(&av, &ac, &cap, (cc && cc[0]) ? cc : "cc");
    l0d_argv_push_words(&av, &ac, &cap, cflags);
    l0d_argv_push(&av, &ac, &cap, "-I.");
    l0d_argv_push(&av, &ac, &cap, "-c");
    l0d_argv_push(&av, &ac, &cap, cpath);
    l0d_argv_push(&av, &ac, &cap, "-o");
    l0d_argv_push(&av, &ac, &cap, opath);
    execvp(av[0], av);
    fprintf(stderr, "lemmy0d: execvp %s failed: %s\n", av[0], strerror(errno));
    _exit(127);
  }
  return pid;
}
#endif

static void emit_sharded_c99(Buf *hdr, const char *hdr_inc, const char *out_dir,
                             size_t nshards, const char *roots_csv,
                             int build_objs, const char *cc, const char *cflags) {
  uint8_t *def_keep = roots_csv ? compute_reachable_defs(roots_csv) : NULL;
  size_t total = g_nhandlers + g_ndefs + g_ndemand_fns + g_ndemand_props;
  ShardItem *items = (ShardItem *)malloc((total ? total : 1u) * sizeof(ShardItem));
  size_t *loads = (size_t *)calloc(nshards, sizeof(size_t));
  CodeGen *cgs = (CodeGen *)calloc(nshards, sizeof(CodeGen));
  Buf *funcs = (Buf *)calloc(nshards, sizeof(Buf));
#if defined(__unix__) || defined(__APPLE__)
  pid_t *pids = build_objs ? (pid_t *)calloc(nshards, sizeof(pid_t)) : NULL;
#endif
  int compile_fail = 0;
  size_t n = 0, i, s;

  if (!items || !loads || !cgs || !funcs) exit(2);
#if defined(__unix__) || defined(__APPLE__)
  if (build_objs && !pids) exit(2);
#else
  (void)cc; (void)cflags;
#endif
  emit_header_c99(hdr);

  if (!def_keep) {
    for (i = 0; i < g_nhandlers; i++) {
      size_t j, w = 4u;
      for (j = 0; j < g_handlers[i].nmethods; j++)
        w += stmts_weight(g_handlers[i].methods[j].body, g_handlers[i].methods[j].nbody);
      items[n].kind = 0; items[n].idx = i; items[n].weight = w; n++;
    }
  }
  for (i = 0; i < g_ndefs; i++) {
    if (def_keep && !def_keep[i]) continue;
    items[n].kind = 1; items[n].idx = i;
    items[n].weight = stmts_weight(g_defs[i].body, g_defs[i].nbody);
    n++;
  }
  if (!def_keep) {
    for (i = 0; i < g_ndemand_fns; i++) {
      if (!g_demand_fns[i].target_name) continue;
      items[n].kind = 2; items[n].idx = i; items[n].weight = 1u; n++;
    }
    for (i = 0; i < g_ndemand_props; i++) {
      size_t w = 2u + expr_weight(g_demand_props[i].prop) + expr_weight(g_demand_props[i].guard) +
                 expr_weight(g_demand_props[i].bound_domain);
      items[n].kind = 3; items[n].idx = i; items[n].weight = w; n++;
    }
  }
  if (n > 1u) qsort(items, n, sizeof(ShardItem), cmp_shard_item_desc);

  /* Give shard 0 a small initial load for gsym table + demand_props table */
  loads[0] = 8u + (def_keep ? 0u : g_ndemand_props / 4u);
  {
    size_t chunk_seq = 0u, clos_seq = 0u;
    for (s = 0; s < nshards; s++) {
      buf_init(&cgs[s].hoisted);
      buf_init(&funcs[s]);
      cgs[s].hdr_decls = hdr;
      cgs[s].all_cgs = cgs;
      cgs[s].all_funcs = funcs;
      cgs[s].all_loads = loads;
      cgs[s].nshards = nshards;
      cgs[s].chunk_seq = &chunk_seq;
      cgs[s].clos_seq = &clos_seq;
    }
    for (i = 0; i < n; i++) {
      size_t best = 0;
      for (s = 1u; s < nshards; s++) {
        if (loads[s] < loads[best]) best = s;
      }
      if (items[i].kind == 1 &&
          (strcmp(g_defs[items[i].idx].name, "lemmy_grammar") == 0 ||
           stmts_has_chunkable_match(g_defs[items[i].idx].body, g_defs[items[i].idx].nbody))) {
        /* Large lists/matches split their chunks across shards, so the body itself is tiny */
        loads[best] += 16u;
      } else {
        loads[best] += items[i].weight;
      }
      if (items[i].kind == 0) emit_one_handler(&cgs[best], &funcs[best], items[i].idx);
      else if (items[i].kind == 1) emit_one_def(&cgs[best], &funcs[best], items[i].idx);
      else if (items[i].kind == 2) emit_one_demand_fn(&funcs[best], items[i].idx);
      else emit_one_demand_prop(&cgs[best], &funcs[best], items[i].idx, 1);
    }
  }
  buf_puts(hdr, "\n#endif /* LEMMYI_GEN_H */\n");

  /* Write header before spawning shard compiles so workers see it immediately. */
  {
    FILE *fh = fopen(hdr_inc, "wb");
    if (!fh) {
      fprintf(stderr, "lemmy0d: cannot write %s\n", hdr_inc);
      exit(1);
    }
    fwrite(hdr->data, 1u, hdr->len, fh);
    fclose(fh);
  }
  if (build_objs) { fflush(stdout); fflush(stderr); }

  {
    ShardItem *sord = (ShardItem *)malloc(nshards * sizeof(ShardItem));
    size_t si;
    if (!sord) exit(2);
    for (s = 0; s < nshards; s++) {
      sord[s].kind = 0;
      sord[s].idx = s;
      sord[s].weight = cgs[s].hoisted.len + funcs[s].len + (s == 0u ? 1024u : 0u);
    }
    if (build_objs && nshards > 1u) qsort(sord, nshards, sizeof(ShardItem), cmp_shard_item_desc);
    for (si = 0; si < nshards; si++) {
      char path[1024], opath[1024];
      Buf out;
      FILE *fc;
      s = sord[si].idx;
      buf_init(&out);
      buf_printf(&out, "/* Generated by lemmy0d shard %lu/%lu — ISO C99 */\n",
                 (unsigned long)s, (unsigned long)nshards);
      buf_printf(&out, "#include \"%s\"\n\n", hdr_inc);
      if (s == 0u) {
        emit_gsym_table(&out);
      }
      if (cgs[s].hoisted.len > 0) buf_put(&out, cgs[s].hoisted.data, cgs[s].hoisted.len);
      if (funcs[s].len > 0) buf_put(&out, funcs[s].data, funcs[s].len);
      if (s == 0u && !def_keep) {
        emit_demand_props_table(&out, 1);
      } else if (s > 0u && cgs[s].hoisted.len == 0 && funcs[s].len == 0) {
        buf_puts(&out, "typedef int lem_empty_shard_dummy;\n");
      }
      snprintf(path, sizeof(path), "%s/shard_%03lu.c", out_dir, (unsigned long)s);
      fc = fopen(path, "wb");
      if (!fc) {
        fprintf(stderr, "lemmy0d: cannot write %s\n", path);
        exit(1);
      }
      fwrite(out.data, 1u, out.len, fc);
      fclose(fc);
      free(out.data);
      free(cgs[s].hoisted.data);
      free(cgs[s].scope_vars.items);
      free(cgs[s].mut_ptr_vars.items);
      free(funcs[s].data);
      if (build_objs && !compile_fail) {
        snprintf(opath, sizeof(opath), "%s/shard_%03lu.o", out_dir, (unsigned long)s);
#if defined(__unix__) || defined(__APPLE__)
        pids[s] = l0d_spawn_cc(cc, cflags, path, opath);
        if (pids[s] < 0) compile_fail = 1;
#else
        {
          char cmd[4096];
          snprintf(cmd, sizeof(cmd), "%s %s -I. -c %s -o %s",
                   (cc && cc[0]) ? cc : "cc", cflags ? cflags : "", path, opath);
          if (system(cmd) != 0) compile_fail = 1;
        }
#endif
      }
    }
    free(sord);
  }

#if defined(__unix__) || defined(__APPLE__)
  if (build_objs) {
    for (s = 0; s < nshards; s++) {
      int st = 0;
      if (pids[s] <= 0) continue;
      while (waitpid(pids[s], &st, 0) < 0 && errno == EINTR) {}
      if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) compile_fail = 1;
    }
    free(pids);
  }
#endif

  free(def_keep);
  free(items);
  free(loads);
  free(cgs);
  free(funcs);
  if (compile_fail) exit(1);
}

int main(int argc, char **argv) {
  const char *out_c = "build/lemmyi_gen.c";
  const char *out_h = "build/lemmyi_gen.h";
  const char *out_dir = NULL;
  const char *roots_csv = NULL;
  const char *cc = NULL;
  const char *cflags = NULL;
  int build_objs = 0;
  size_t nshards = 0u;
  int i;
  Buf hdr, src;
  FILE *fc, *fh;

  /* Register built-in enum constructors */
  add_enum_var("Option", "none", "none", 0u);
  add_enum_var("Option", "some", "some", 1u);
  add_enum_var("Result", "Ok", "Result.Ok", 1u);
  add_enum_var("Result", "Err", "Result.Err", 1u);

  for (i = 1; i < argc; i++) {
    if (strcmp(argv[i], "-o") == 0 && i + 1 < argc) {
      out_c = argv[++i];
    } else if (strcmp(argv[i], "-h") == 0 && i + 1 < argc) {
      out_h = argv[++i];
    } else if (strcmp(argv[i], "-d") == 0 && i + 1 < argc) {
      out_dir = argv[++i];
    } else if (strncmp(argv[i], "--shards=", 9) == 0) {
      nshards = (size_t)strtoul(argv[i] + 9, NULL, 10);
    } else if (strcmp(argv[i], "--shards") == 0 && i + 1 < argc) {
      nshards = (size_t)strtoul(argv[++i], NULL, 10);
    } else if (strncmp(argv[i], "--roots=", 8) == 0) {
      roots_csv = argv[i] + 8;
    } else if (strcmp(argv[i], "--roots") == 0 && i + 1 < argc) {
      roots_csv = argv[++i];
    } else if (strcmp(argv[i], "--build-objs") == 0) {
      build_objs = 1;
    } else if (strcmp(argv[i], "--cc") == 0 && i + 1 < argc) {
      cc = argv[++i];
    } else if (strcmp(argv[i], "--cflags") == 0 && i + 1 < argc) {
      cflags = argv[++i];
    } else if (argv[i][0] == '-') {
      fprintf(stderr, "usage: lemmy0d [-o out.c | -d out_dir --shards=N [--roots=a,b] [--build-objs --cc CC --cflags F]] [-h out.h] file1.demand ...\n");
      return 1;
    } else {
      TokVec raw, filt;
      Parser p;
      memset(&raw, 0, sizeof(raw));
      memset(&filt, 0, sizeof(filt));
      lex_file(argv[i], &raw);
      filter_tokens(&raw, &filt);
      p.toks = filt.items;
      p.len = filt.len;
      p.pos = 0;
      parse_file_decls(&p);
      free(raw.items);
      free(filt.items);
    }
  }

  build_sym_indices();
  buf_init(&hdr);
  buf_init(&src);

  if (out_dir != NULL) {
    if (nshards < 1u) nshards = 16u;
    emit_sharded_c99(&hdr, out_h, out_dir, nshards, roots_csv, build_objs, cc, cflags);
  } else {
    emit_all_c99(&hdr, &src, out_h);
    fh = fopen(out_h, "wb");
    if (!fh) {
      fprintf(stderr, "lemmy0d: cannot write %s\n", out_h);
      return 1;
    }
    fwrite(hdr.data, 1u, hdr.len, fh);
    fclose(fh);
    fc = fopen(out_c, "wb");
    if (!fc) {
      fprintf(stderr, "lemmy0d: cannot write %s\n", out_c);
      return 1;
    }
    fwrite(src.data, 1u, src.len, fc);
    fclose(fc);
  }

  free(hdr.data);
  free(src.data);
  return 0;
}
#endif /* !LEM0D_PART || LEM0D_PART == 10 */
