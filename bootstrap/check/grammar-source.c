/* Maintenance-only export of the compiled normative grammar. This executable
   does not participate in the compiler bootstrap or production parsing. */
#define main lemmy0_main
#include "../lemmy0_driver.c"
#undef main

static void grammar_string(const char *s, size_t n) {
  size_t i;
  putchar('"');
  for (i = 0; i < n; i++) {
    unsigned char c = (unsigned char)s[i];
    if (c == '"' || c == '\\') { putchar('\\'); putchar(c); }
    else if (c < 32) printf("\\u%04x", (unsigned)c);
    else putchar(c);
  }
  putchar('"');
}

static void grammar_value(LemVal value) {
  size_t i;
  switch (value.tag) {
    case LEM_STR: grammar_string(value.v.str.data, value.v.str.len); break;
    case LEM_SYM: {
      const char *s = lem_sym_str(value.v.sym);
      grammar_string(s, strlen(s));
      break;
    }
    case LEM_BOOL: fputs(value.v.b ? "true" : "false", stdout); break;
    case LEM_LIST:
      putchar('[');
      for (i = 0; i < value.v.seq->len; i++) {
        if (i) putchar(',');
        grammar_value(value.v.seq->items[i]);
      }
      putchar(']');
      break;
    case LEM_ENUM: {
      const char *s = lem_sym_str(value.v.en->var_sym);
      putchar('['); grammar_string(s, strlen(s));
      for (i = 0; i < value.v.en->nargs; i++) {
        putchar(','); grammar_value(value.v.en->args[i]);
      }
      putchar(']');
      break;
    }
    default: fputs("unsupported grammar value\n", stderr); exit(2);
  }
}

int main(void) {
  LemVal productions = lem_fn_lemmy_grammar();
  size_t i;
  putchar('{');
  for (i = 0; i < productions.v.seq->len; i++) {
    LemVal p = productions.v.seq->items[i];
    if (i) putchar(',');
    grammar_value(lem_rec_get(p, lem_intern_sym("name"))); putchar(':');
    grammar_value(lem_rec_get(p, lem_intern_sym("rhs")));
  }
  puts("}");
  return ferror(stdout) ? 2 : 0;
}
