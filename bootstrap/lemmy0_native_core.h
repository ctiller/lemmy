/* Internal ownership handoff from compiled Core assembly to the seed AST ABI.
   Tables contain dense token IDs. The receiver frees storage after parsing;
   the table pointers are borrowed from that storage. No LemVal arena escapes. */
#ifndef LEMMY0_NATIVE_CORE_H
#define LEMMY0_NATIVE_CORE_H

typedef struct {
  void *storage;
  size_t count;
  const uint8_t *types;
  const uint8_t *type_tags;
} LemNativeCoreTables;

/* Generated Core memory has little-endian words on every C host. */
static inline uint64_t lem_native_type_field(const LemNativeCoreTables *tables,
                                           size_t id, size_t field) {
  const uint8_t *p = tables->types + (id * 7u + field) * 8u;
  uint64_t value = 0;
  size_t i;
  for (i = 0; i < 8u; i++) value |= (uint64_t)p[i] << (i * 8u);
  return value;
}

LemVal lem_native_core_frontend(const char *source, size_t length,
                               int *accepted, LemNativeCoreTables *tables);
#endif
