/* Internal ownership handoff from compiled Core assembly to the seed AST ABI.
   Tables contain dense token IDs. The receiver frees storage after parsing;
   the table pointers are borrowed from that storage. No LemVal arena escapes. */
#ifndef LEMMY0_NATIVE_CORE_H
#define LEMMY0_NATIVE_CORE_H

typedef struct {
  void *storage;
  size_t count;
  size_t item_count;
  const uint8_t *mates;
  const uint8_t *types;
  const uint8_t *type_tags;
  const uint8_t *inits;
  const uint8_t *init_tags;
  const uint8_t *decls;
  const uint8_t *arch;
  const uint8_t *arch_tags;
  const uint8_t *items;
  const uint8_t *bodies;
  const uint8_t *events;
} LemNativeCoreTables;

/* Generated Core memory has little-endian words on every C host. */
static inline uint64_t lem_native_table_word(const uint8_t *table, size_t index) {
  const uint8_t *p = table + index * 8u;
  uint64_t value = 0;
  size_t i;
  for (i = 0; i < 8u; i++) value |= (uint64_t)p[i] << (i * 8u);
  return value;
}

static inline uint64_t lem_native_type_field(const LemNativeCoreTables *tables,
                                           size_t id, size_t field) {
  return lem_native_table_word(tables->types, id * 7u + field);
}

static inline uint64_t lem_native_init_field(const LemNativeCoreTables *tables,
                                           size_t id, size_t field) {
  return lem_native_table_word(tables->inits, id * 5u + field);
}

static inline size_t lem_native_decl_field(const LemNativeCoreTables *tables,
                                          size_t id, size_t field) {
  return (size_t)lem_native_table_word(tables->decls, id * 11u + field);
}

static inline size_t lem_native_arch_field(const LemNativeCoreTables *tables,
                                          size_t id, size_t field) {
  return (size_t)lem_native_table_word(tables->arch, id * 8u + field);
}

static inline size_t lem_native_item_field(const LemNativeCoreTables *tables,
                                          size_t id, size_t field) {
  return (size_t)lem_native_table_word(tables->items, id * 8u + field);
}

static inline size_t lem_native_body_field(const LemNativeCoreTables *tables,
                                          size_t id, size_t field) {
  return (size_t)lem_native_table_word(tables->bodies, id * 7u + field);
}

typedef struct {
  uint8_t *tags;
  uint8_t *text;
  uint64_t *spans;
  size_t count;
  size_t text_cap;
} LemNativeFlatTokens;

LemVal lem_native_core_frontend(const char *source, size_t length,
                               int *accepted, LemNativeCoreTables *tables);
int lem_native_core_frontend_flat(const char *source, size_t length,
                                  int *accepted, LemNativeCoreTables *tables,
                                  LemNativeFlatTokens *flat);
#endif
