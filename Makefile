CC      ?= gcc
LD      ?= ld
CFLAGS  ?= -std=c99 -pedantic -Wall -Wextra -Werror -O2
PIPE_FLAG ?= -pipe
_ENV_PROBE := $(shell printf '%s %s %s %s' \
	"$$($(CC) --version 2>/dev/null | grep -q 'Free Software Foundation' && echo 1 || echo 0)" \
	"$$(command -v ld.lld >/dev/null 2>&1 && echo -fuse-ld=lld || echo _)" \
	"$$(nproc 2>/dev/null || echo 16)" \
	"$$(command -v ld.lld 2>/dev/null || command -v ld.lld-21 2>/dev/null || echo _)")
CC_IS_GCC := $(word 1,$(_ENV_PROBE))
LD_FAST   := $(filter-out _,$(word 2,$(_ENV_PROBE)))
NJOBS     := $(word 3,$(_ENV_PROBE))
_LD_LLD   := $(filter-out _,$(word 4,$(_ENV_PROBE)))
ifneq (,$(filter default file,$(origin LD)))
STAGE4_LD := $(if $(_LD_LLD),$(_LD_LLD),$(LD))
else
STAGE4_LD := $(LD)
endif
BOOT_LEAN      := -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-ident
LEMMY0D_CFLAGS ?= -std=c99 -pedantic -Wall -Wextra -Werror -O0 $(BOOT_LEAN) $(PIPE_FLAG)
BOOTSTRAP_O1   ?= -std=c99 -pedantic -Wall -Wextra -Werror -O1 $(BOOT_LEAN) $(PIPE_FLAG)
ifeq ($(CC_IS_GCC),1)
BOOTSTRAP_OG   ?= -std=c99 -pedantic -Wall -Wextra -Werror -Og -fno-guess-branch-probability -fno-reorder-blocks -fno-shrink-wrap -fno-split-wide-types -fno-ipa-profile -fno-ipa-pure-const -fno-ipa-reference -fno-tree-fre -fno-tree-dse -fno-tree-sra -fno-tree-ter -fno-tree-slsr -fno-tree-ch -fno-tree-dominator-opts -fno-tree-bit-ccp -fno-tree-sink -fno-forward-propagate -fno-cprop-registers -fno-combine-stack-adjustments $(BOOT_LEAN) $(PIPE_FLAG)
else
BOOTSTRAP_OG   ?= $(BOOTSTRAP_O1)
endif
BOOTSTRAP_O0   ?= -std=c99 -pedantic -Wall -Wextra -Werror -O0 $(BOOT_LEAN) $(PIPE_FLAG)

MIN_DEMAND_SRCS := \
	lemmyi/ast.demand \
	lemmyi/layout.demand \
	lemmyi/ops.demand

SHARDS_8  := 000 001 002 003 004 005 006 007
SHARDS_16 := $(SHARDS_8) 008 009 010 011 012 013 014 015
SHARDS_32 := $(SHARDS_16) 016 017 018 019 020 021 022 023 024 025 026 027 028 029 030 031
SHARDS_40 := $(SHARDS_32) 032 033 034 035 036 037 038 039
SHARDS_48 := $(SHARDS_16) \
	016 017 018 019 020 021 022 023 024 025 026 027 028 029 030 031 \
	032 033 034 035 036 037 038 039 040 041 042 043 044 045 046 047
SHARDS_64 := $(SHARDS_48) \
	048 049 050 051 052 053 054 055 056 057 058 059 060 061 062 063
SHARDS_96 := $(SHARDS_64) \
	064 065 066 067 068 069 070 071 072 073 074 075 076 077 078 079 \
	080 081 082 083 084 085 086 087 088 089 090 091 092 093 094 095

DEMAND_SRCS := \
	lemmyi/ast.demand \
	lemmyi/layout.demand \
	lemmyi/ops.demand \
	lemmyi/mem.demand \
	lemmyi/step.demand \
	lemmyi/grammar.demand \
	lemmyi/store.demand \
	lemmyi/lemmyi.demand \
	lemmyi/check/grammar.demand \
	lemmyi/check/store.demand \
	lemmyi/check/layout_ssa.demand \
	lemmyi/check/ops_float.demand \
	lemmyi/check/rc11_concurrency.demand \
	lemmyi/check/c99_refinement.demand \
	lemmyi/check/bootstrap_streams.demand \
	lemmyi/check/bootstrap_memory.demand \
	lemmyi/check/bootstrap_parser.demand \
	lemmyi/check/bootstrap_native_lexer.demand \
	lemmyi/check/bootstrap_native_frontend.demand \
	lemmyi/check/bootstrap_global_data.demand \
	lemmyi/check/bootstrap_wide_globals.demand \
	lemmyi/check/bootstrap_build.demand \
	lemmyi/check/bootstrap_budgets.demand \
	lemmyi/check/bootstrap_allocations.demand \
	lemmyi/check/bootstrap_native_stack.demand \
	lemmyi/check/bootstrap_allocation_lookup.demand \
	lemmyi/check/bootstrap_lexer.demand \
	lemmyi/check/bootstrap_literals.demand \
	lemmyi/check/bootstrap_seed_data.demand \
	lemmyi/check/bootstrap_seed_types.demand \
	lemmyi/check/bootstrap_lemmy1.demand \
	lemmyi/check/bootstrap_records.demand \
	lemmyi/check/bootstrap_control.demand \
	lemmyi/check/bootstrap_expressions.demand \
	lemmyi/check/bootstrap_calls.demand \
	lemmyi/check/bootstrap_scalar.demand \
	lemmyi/check/bootstrap_speed.demand \
	lemmyi/check/bootstrap_returns.demand \
	lemmyi/check/bootstrap_scopes.demand \
	lemmyi/check/bootstrap_conditions.demand \
	lemmyi/check/bootstrap_lists.demand \
	lemmyi/check/bootstrap_comparisons.demand \
	lemmyi/check/bootstrap_local_types.demand \
	lemmyi/check/bootstrap_raw_types.demand \
	lemmyi/check/bootstrap_raw_calls.demand \
	lemmyi/check/bootstrap_raw_extracts.demand \
	lemmyi/check/bootstrap_blocks.demand \
	lemmyi/check/known_bootstrap_block_validation.demand \
	lemmyi/check/bootstrap_equality.demand \
	lemmyi/check/bootstrap_lemmy2_lexer.demand \
	lemmyi/check/bootstrap_lemmy2_reader.demand \
	lemmyi/check/bootstrap_lemmy2_types.demand \
	lemmyi/check/bootstrap_lemmy2_initializers.demand \
	lemmyi/check/bootstrap_lemmy2_declarations.demand \
	lemmyi/check/bootstrap_lemmy2_control.demand \
	lemmyi/check/bootstrap_lemmy2_instructions.demand \
	lemmyi/check/bootstrap_lemmy2_arch_expressions.demand \
	lemmyi/check/bootstrap_lemmy2_headers.demand \
	lemmyi/check/bootstrap_lemmy2_bodies.demand \
	lemmyi/check/bootstrap_lemmy2_programs.demand \
	lemmyi/check/bootstrap_lemmy2_patterns.demand \
	lemmyi/check/bootstrap_lemmy2_terminals.demand \
	lemmyi/check/bootstrap_lemmy2_parser.demand \
	lemmyi/check/bootstrap_lemmy2_continuations.demand \
	lemmyi/check/bootstrap_lemmy2_core_source.demand \
	lemmyi/check/bootstrap_core_tables.demand \
	lemmyi/check/bootstrap_core_type_values.demand \
	lemmyi/check/bootstrap_core_init_values.demand \
	lemmyi/check/bootstrap_core_decl_values.demand \
	lemmyi/check/bootstrap_core_flow_values.demand \
	lemmyi/check/bootstrap_core_flow_growth.demand \
	lemmyi/check/bootstrap_core_instruction_values.demand \
	lemmyi/check/bootstrap_core_instruction_float_values.demand \
	lemmyi/check/bootstrap_core_instruction_storage.demand \
	lemmyi/check/bootstrap_core_arch_values.demand \
	lemmyi/check/bootstrap_core_arch_storage.demand \
	lemmyi/check/bootstrap_core_parameters.demand \
	lemmyi/check/bootstrap_lemmy2_data.demand \
	lemmyi/check/bootstrap_lemmy2_data_ranges.demand \
	lemmyi/check/bootstrap_lemmy2_definitions.demand \
	lemmyi/check/bootstrap_lemmy2_blocks.demand \
	lemmyi/check/bootstrap_lemmy2_statements.demand \
	lemmyi/check/bootstrap_lemmy2_postfix.demand \
	lemmyi/check/bootstrap_lemmy2_atoms.demand \
	lemmyi/check/bootstrap_lemmy2_terms.demand \
	lemmyi/check/bootstrap_lemmy2_expressions.demand \
	lemmyi/check/bootstrap_lemmy2_surface_bodies.demand \
	lemmyi/check/bootstrap_lemmy2_declaration_graph.demand \
	lemmyi/check/bootstrap_lemmy2_data_graph.demand \
	lemmyi/check/bootstrap_lemmy2_files.demand \
	lemmyi/check/bootstrap_lemmy2_file_graphs.demand \
	lemmyi/check/bootstrap_lemmy2_match_arms.demand \
	lemmyi/check/bootstrap_lemmy2_pattern_graphs.demand \
	lemmyi/check/bootstrap_lemmy2_shells.demand \
	lemmyi/check/bootstrap_lemmy2_branches.demand \
	lemmyi/check/bootstrap_lemmy2_conditional_values.demand \
	lemmyi/check/bootstrap_lemmy2_match_values.demand \
	lemmyi/check/bootstrap_lemmy2_let_values.demand \
	lemmyi/check/bootstrap_lemmy2_enum_values.demand \
	lemmyi/check/bootstrap_lemmy2_loops.demand \
	lemmyi/check/bootstrap_lemmy2_records.demand \
	lemmyi/check/bootstrap_lemmy2_assignments.demand \
	lemmyi/check/bootstrap_lemmy2_updates.demand \
	lemmyi/check/bootstrap_lemmy2_nested_records.demand \
	lemmyi/check/bootstrap_lemmy2_path_assignments.demand

.PHONY: all lemmy2 lemmyk1 lemmyc1 lemmyk2 lemmyc2 lemmyi2 lemmyk3 lemmyc3 lemmyi3 lemmyc lemmyd lemmy check check-streams check-lemmy2 check-lemmy2-bl check-lemmy2-kernel check-lemmyc-kernel check-lemmyc-backends check-lemmyc-frontend check-fv check-prover-cic check-proofs check-safety check-refinement check-daemon check-stage3 check-stage45 check-fuzz fuzz-demo fuzz-lemmyk fuzz-frontend fuzz-pipeline clean

all: build/lemmy0d build/lemmy0 build/lemmy1 build/lemmy0-native build/lemmy0-front build/lemmy0-tables

lemmy2: build/lemmy2
lemmyk1: build/lemmyk1
lemmyc1: build/lemmyc1
lemmyk2: build/lemmyk2
lemmyc2: build/lemmyc2
lemmyi2: build/lemmyi2
lemmyk3: build/lemmyk3
lemmyc3: build/lemmyc3
lemmyi3: build/lemmyi3
lemmyc: build/lemmyc2
lemmyd: build/lemmyd
lemmy: build/lemmy

STAGE3_CFLAGS ?= $(BOOTSTRAP_OG)
STAGE3_COLD_CFLAGS ?= $(BOOTSTRAP_O0) -fomit-frame-pointer
STAGE3_COLD_THRESHOLD ?= 2500

build/lemmy0d: bootstrap/lemmy0d.c
	@mkdir -p build
	@set -e; pids=""; for p in 1 2 3 4 5 6 7 8 9 10; do \
		$(CC) $(LEMMY0D_CFLAGS) -DLEM0D_PART=$$p -c bootstrap/lemmy0d.c -o build/lemmy0d_p$$p.o & \
		pids="$$pids $$!"; \
	done; for pid in $$pids; do wait $$pid; done
	$(CC) $(LD_FAST) build/lemmy0d_p1.o build/lemmy0d_p2.o build/lemmy0d_p3.o build/lemmy0d_p4.o build/lemmy0d_p5.o build/lemmy0d_p6.o build/lemmy0d_p7.o build/lemmy0d_p8.o build/lemmy0d_p9.o build/lemmy0d_p10.o -o build/lemmy0d

build/lemmy0d_rt.o: bootstrap/lemmy0d_rt.h
	@mkdir -p build
	@printf '#define LEMMY0D_RT_IMPL\n#include "bootstrap/lemmy0d_rt.h"\n' > build/lemmy0d_rt.c
	$(CC) $(BOOTSTRAP_O1) -I. -c build/lemmy0d_rt.c -o $@

LEMMY0D_RT_FAST_PARTS := build/lemmy0d_rt_fast_p1.o build/lemmy0d_rt_fast_p2.o build/lemmy0d_rt_fast_p3.o build/lemmy0d_rt_fast_p4.o build/lemmy0d_rt_fast_p5.o

build/lemmy0d_rt_fast_p%.o: bootstrap/lemmy0d_rt.h
	@mkdir -p build
	@printf '#define LEMMY0D_RT_IMPL\n#define LEMMY0D_RT_PART %s\n#include "bootstrap/lemmy0d_rt.h"\n' $* > build/lemmy0d_rt_fast_p$*.c
	$(CC) $(BOOTSTRAP_O1) -I. -c build/lemmy0d_rt_fast_p$*.c -o $@

# Minimal compiled lemmyi subset (ast + layout + ops: normative check_program + layout/ops)
LEMMYI_MIN_ROOTS := agg_elem_type,check_program,decode_val,encode_zero,is_int_scalar,packed_offsets_walk,pow2,resolve_type,scalar_bit_width,s_min,struct_field_offset,struct_layout_walk,type_align,type_size,type_stride,wrap_bits
LEMMYI_MIN_OBJS := $(foreach s,$(SHARDS_40),build/lemmyi_min_s/shard_$(s).o)

build/lemmyi_min_s/.objs: build/lemmy0d $(MIN_DEMAND_SRCS) bootstrap/lemmy0d_rt.h
	@mkdir -p build/lemmyi_min_s
	./build/lemmy0d -d build/lemmyi_min_s -h build/lemmyi_min.h --shards=40 --roots=$(LEMMYI_MIN_ROOTS) --build-objs --cc "$(CC)" --cflags "$(BOOTSTRAP_O0)" $(MIN_DEMAND_SRCS)
	@touch $@

LEMMY0_FAST_PARTS := build/lemmy0_driver_fast_p1.o build/lemmy0_driver_fast_p2.o build/lemmy0_driver_fast_p3.o build/lemmy0_driver_fast_p4.o build/lemmy0_driver_fast_p5.o build/lemmy0_driver_fast_p6.o build/lemmy0_driver_fast_p7.o build/lemmy0_driver_fast_p8.o build/lemmy0_driver_fast_p9.o build/lemmy0_driver_fast_p10.o build/lemmy0_driver_fast_p11.o

build/lemmy0_driver_fast_p%.o: bootstrap/lemmy0_driver.c bootstrap/lemmy0_native_emit.h bootstrap/lemmy0d_rt.h
	@mkdir -p build
	$(CC) $(BOOTSTRAP_OG) -DLEM_FAST_DRIVER -DLEM_FAST_PART=$* -DLEM_EXT_RT -DLEM_FAST_NO_GEN_HDR -I. -c bootstrap/lemmy0_driver.c -o $@

build/lemmy0-fast: $(LEMMY0_FAST_PARTS) $(LEMMY0D_RT_FAST_PARTS) build/lemmyi_min_s/.objs
	$(CC) $(LD_FAST) $(LEMMY0_FAST_PARTS) $(LEMMY0D_RT_FAST_PARTS) $(LEMMYI_MIN_OBJS) -o $@

# Preserve exact single-file generation rules for parallel-generation.sh
build/lemmyi_gen.c: build/lemmy0d $(DEMAND_SRCS)
	@mkdir -p build
	./build/lemmy0d -o build/lemmyi_gen.c -h build/lemmyi_gen.h $(DEMAND_SRCS)

build/lemmyi_gen.h: build/lemmyi_gen.c
	@test -f $@ || ./build/lemmy0d -o build/lemmyi_gen.c -h build/lemmyi_gen.h $(DEMAND_SRCS)

# Sharded parallel compilation of all 110 demand files into build/lemmyi_gen.o
LEMMYI_GEN_SRCS := $(foreach s,$(SHARDS_64),build/lemmyi_gen_s/shard_$(s).c)
LEMMYI_GEN_OBJS := $(LEMMYI_GEN_SRCS:.c=.o)

build/lemmyi_gen_s/.stamp: build/lemmy0d $(DEMAND_SRCS)
	@mkdir -p build/lemmyi_gen_s
	./build/lemmy0d -d build/lemmyi_gen_s -h build/lemmyi_gen_s/lemmyi_gen.h --shards=64 $(DEMAND_SRCS)
	@touch $@

$(LEMMYI_GEN_SRCS) build/lemmyi_gen_s/lemmyi_gen.h: build/lemmyi_gen_s/.stamp
	@test -f $@

build/lemmyi_gen_s/shard_%.o: build/lemmyi_gen_s/shard_%.c build/lemmyi_gen_s/lemmyi_gen.h build/lemmyi_gen_s/.stamp bootstrap/lemmy0d_rt.h
	$(CC) $(BOOTSTRAP_O1) -I. -c $< -o $@

build/lemmyi_gen.o: $(LEMMYI_GEN_OBJS)
	$(LD) -r $(LEMMYI_GEN_OBJS) -o $@

build/lemmy0: bootstrap/lemmy0_driver.c bootstrap/lemmy0_native_emit.h bootstrap/lemmy0_replay.h bootstrap/lemmy0_replay_checks.h bootstrap/lemmy0d_rt.h bootstrap/lemmy0_stream_checks.h bootstrap/lemmy0_lowering_checks.h bootstrap/lemmy0_seed_checks.h bootstrap/lemmy0_lex2_checks.h build/lemmyi_gen.o build/lemmyi_gen.h build/lemmy0d_rt.o
	$(CC) $(BOOTSTRAP_O1) $(LD_FAST) -DLEM_EXT_RT -I. bootstrap/lemmy0_driver.c build/lemmy0d_rt.o build/lemmyi_gen.o -o build/lemmy0

build/lemmy2-lexer-library.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/lexer-library.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/lexer-library.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-lexer-library.c: build/lemmy2-lexer-library.core build/lemmy0
	./build/lemmy0 $< -o $@

build/lemmy0_native_lexer.o: bootstrap/lemmy0_native_lexer.c build/lemmy2-lexer-library.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h
	$(CC) $(CFLAGS) -DLEM_FAST_MEM -I. -c bootstrap/lemmy0_native_lexer.c -o $@

build/lemmy0-native: build/lemmy0 build/lemmy0_native_lexer.o build/lemmy0d_rt.o bootstrap/lemmy0_replay.h bootstrap/lemmy0_replay_checks.h
	$(CC) $(BOOTSTRAP_O1) $(LD_FAST) -DLEM_EXT_RT -DLEM_NATIVE_LEXER -I. bootstrap/lemmy0_driver.c build/lemmy0d_rt.o build/lemmy0_native_lexer.o build/lemmyi_gen.o -o $@

build/lemmy0-native-quick: bootstrap/check/native-core-budget.c bootstrap/check/cpu-budget.h build/lemmy0-native
	$(CC) $(CFLAGS) $(LD_FAST) -I. bootstrap/check/native-core-budget.c build/lemmy0_native_lexer.o build/lemmyi_gen.o -o $@

FRONTEND_SRCS := bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/lemmy2/parser.lemmy1 bootstrap/lemmy2/grammar.lemmy1 bootstrap/lemmy2/lexer-library.lemmy1

build/lemmy2-frontend-library.core: $(FRONTEND_SRCS) build/lemmy1
	cat $(FRONTEND_SRCS) | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-frontend-library.c: build/lemmy2-frontend-library.core build/lemmy0-native
	./build/lemmy0-native $< -o $@

build/lemmy0_native_frontend.o: bootstrap/lemmy0_native_lexer.c build/lemmy2-frontend-library.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h
	$(CC) $(CFLAGS) -DLEM_FAST_MEM -DLEM_NATIVE_FRONTEND -I. -c bootstrap/lemmy0_native_lexer.c -o $@

build/lemmy0-front: build/lemmy0-native build/lemmy0_native_frontend.o build/lemmy0d_rt.o bootstrap/lemmy0_replay.h bootstrap/lemmy0_replay_checks.h
	$(CC) $(BOOTSTRAP_O1) $(LD_FAST) -DLEM_EXT_RT -DLEM_NATIVE_LEXER -DLEM_NATIVE_FRONTEND -I. bootstrap/lemmy0_driver.c build/lemmy0d_rt.o build/lemmy0_native_frontend.o build/lemmyi_gen.o -o $@

build/lemmy0-front-quick: bootstrap/check/frontend-core-budget.c bootstrap/check/cpu-budget.h build/lemmy0-front
	$(CC) $(CFLAGS) $(LD_FAST) -I. bootstrap/check/frontend-core-budget.c build/lemmy0_native_frontend.o build/lemmyi_gen.o -o $@

CORE_ASSEMBLY_SRCS := bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/lemmy2/headers.lemmy1 bootstrap/lemmy2/lines.lemmy1 bootstrap/lemmy2/bodies.lemmy1 bootstrap/lemmy2/arch-expressions.lemmy1 bootstrap/lemmy2/programs.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/lemmy2/core-source.lemmy1

build/lemmy2-core-library.core: $(CORE_ASSEMBLY_SRCS) bootstrap/lemmy2/lexer-library.lemmy1 build/lemmy1
	cat $(CORE_ASSEMBLY_SRCS) bootstrap/lemmy2/lexer-library.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-core-library.c: build/lemmy2-core-library.core build/lemmy0-front
	./build/lemmy0-front $< -o $@

build/lemmy0_native_core.o: bootstrap/lemmy0_native_core.h bootstrap/lemmy0_native_lexer.c build/lemmy2-core-library.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h
	$(CC) $(CFLAGS) -DLEM_FAST_MEM -DLEM_NATIVE_FRONTEND -DLEM_CORE_TABLES -I. -c bootstrap/lemmy0_native_lexer.c -o $@

build/lemmy0-tables: build/lemmy0-front build/lemmy0_native_core.o build/lemmy0d_rt.o bootstrap/lemmy0_replay.h bootstrap/lemmy0_replay_checks.h
	$(CC) $(BOOTSTRAP_O1) $(LD_FAST) -DLEM_EXT_RT -DLEM_NATIVE_LEXER -DLEM_NATIVE_FRONTEND -DLEM_CORE_TABLES -I. bootstrap/lemmy0_driver.c build/lemmy0d_rt.o build/lemmy0_native_core.o build/lemmyi_gen.o -o $@

build/lemmy0-tables-quick: bootstrap/check/frontend-core-budget.c bootstrap/check/cpu-budget.h build/lemmy0-tables
	$(CC) $(CFLAGS) $(LD_FAST) -DLEM_CORE_TABLES -I. bootstrap/check/frontend-core-budget.c build/lemmy0_native_core.o build/lemmyi_gen.o -o $@

build/lemmy1.c: bootstrap/lemmy1.core build/lemmy0
	./build/lemmy0 bootstrap/lemmy1.core -o $@

build/lemmy1: bootstrap/lemmy1.core build/lemmy0-fast bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_stdio.h
	@mkdir -p build/lemmy1_s
	./build/lemmy0-fast bootstrap/lemmy1.core -d build/lemmy1_s --shards=16 --build $@ --cc "$(CC)" --cflags "$(BOOTSTRAP_OG) -DLEM_STDIO -DLEM_FAST_MEM -DLEM_EXT_RT" --ldflags "$(LD_FAST)" --core-hdr build/lemmyi_min.h --extra-objs "$(LEMMY0D_RT_FAST_PARTS) $(LEMMYI_MIN_OBJS)"

build/lemmy1-quick: bootstrap/check/lowering-budget.c bootstrap/check/cpu-budget.h build/lemmy1.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lowering-budget.c build/lemmyi_gen.o -o $@

build/lemmy0-quick: bootstrap/check/core-budget.c bootstrap/check/cpu-budget.h build/lemmy0
	$(CC) $(CFLAGS) -I. bootstrap/check/core-budget.c build/lemmyi_gen.o -o $@

build/lemmy0-sanitized: bootstrap/check/core-budget.c bootstrap/check/cpu-budget.h build/lemmy0
	$(CC) $(CFLAGS) -fsanitize=address -fno-omit-frame-pointer -fno-pie -no-pie -I. bootstrap/check/core-budget.c build/lemmyi_gen.o -o $@

build/lemmy0-scoped: bootstrap/check/core-budget.c bootstrap/check/cpu-budget.h build/lemmy0
	$(CC) $(CFLAGS) -DLEM_ARENA_LIMIT=117440512 -I. bootstrap/check/core-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-lex.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/check/lemmy2-lex.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/check/lemmy2-lex.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-lex.c: build/lemmy2-lex.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-lex-quick: bootstrap/check/lemmy2-lex-budget.c bootstrap/check/cpu-budget.h build/lemmy2-lex.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-lex-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-read.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/check/lemmy2-read.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/check/lemmy2-read.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-read.c: build/lemmy2-read.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-read-quick: bootstrap/check/lemmy2-read-budget.c bootstrap/check/cpu-budget.h build/lemmy2-read.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-read-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-types.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/check/lemmy2-types.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/check/lemmy2-types.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-types.c: build/lemmy2-types.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-types-quick: bootstrap/check/lemmy2-types-budget.c bootstrap/check/cpu-budget.h build/lemmy2-types.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-types-budget.c build/lemmyi_gen.o -o $@

# Optional maintenance export; normal builds use the checked-in Lemmy image.
build/grammar-source: bootstrap/check/grammar-source.c build/lemmy0 build/lemmyi_gen.o build/lemmyi_gen.h
	$(CC) $(CFLAGS) -I. bootstrap/check/grammar-source.c build/lemmyi_gen.o -o $@

build/lemmy2-continuations.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/check/lemmy2-continuations.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/check/lemmy2-continuations.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-continuations.c: build/lemmy2-continuations.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-continuations-quick: bootstrap/check/lemmy2-continuations-budget.c bootstrap/check/cpu-budget.h build/lemmy2-continuations.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-continuations-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-parse-graph.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/lemmy2/parser.lemmy1 bootstrap/check/lemmy2-parse-graph.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/lemmy2/parser.lemmy1 bootstrap/check/lemmy2-parse-graph.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-parse-graph.c: build/lemmy2-parse-graph.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-parse-graph-quick: bootstrap/check/lemmy2-parse-graph-budget.c bootstrap/check/cpu-budget.h build/lemmy2-parse-graph.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-parse-graph-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-parser.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/lemmy2/parser.lemmy1 bootstrap/lemmy2/grammar.lemmy1 bootstrap/check/lemmy2-parser.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/lemmy2/parser.lemmy1 bootstrap/lemmy2/grammar.lemmy1 bootstrap/check/lemmy2-parser.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-parser.c: build/lemmy2-parser.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-parser-quick: bootstrap/check/lemmy2-parser-budget.c bootstrap/check/cpu-budget.h build/lemmy2-parser.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-parser-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-terminals.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/check/lemmy2-terminals.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/check/lemmy2-terminals.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-terminals.c: build/lemmy2-terminals.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-terminals-quick: bootstrap/check/lemmy2-terminals-budget.c bootstrap/check/cpu-budget.h build/lemmy2-terminals.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-terminals-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-patterns.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/patterns.lemmy1 bootstrap/check/lemmy2-patterns.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/patterns.lemmy1 bootstrap/check/lemmy2-patterns.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-patterns.c: build/lemmy2-patterns.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-patterns-quick: bootstrap/check/lemmy2-patterns-budget.c bootstrap/check/cpu-budget.h build/lemmy2-patterns.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-patterns-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-initializers.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/check/lemmy2-initializers.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/check/lemmy2-initializers.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-initializers.c: build/lemmy2-initializers.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-initializers-quick: bootstrap/check/lemmy2-initializers-budget.c bootstrap/check/cpu-budget.h build/lemmy2-initializers.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-initializers-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-declarations.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/check/lemmy2-declarations.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/check/lemmy2-declarations.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-declarations.c: build/lemmy2-declarations.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-declarations-quick: bootstrap/check/lemmy2-declarations-budget.c bootstrap/check/cpu-budget.h build/lemmy2-declarations.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-declarations-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-control.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/check/lemmy2-control.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/check/lemmy2-control.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-control.c: build/lemmy2-control.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-control-quick: bootstrap/check/lemmy2-control-budget.c bootstrap/check/cpu-budget.h build/lemmy2-control.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-control-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-instructions.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/check/lemmy2-instructions.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/check/lemmy2-instructions.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-instructions.c: build/lemmy2-instructions.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-instructions-quick: bootstrap/check/lemmy2-instructions-budget.c bootstrap/check/cpu-budget.h build/lemmy2-instructions.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-instructions-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-programs.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/lemmy2/headers.lemmy1 bootstrap/lemmy2/lines.lemmy1 bootstrap/lemmy2/bodies.lemmy1 bootstrap/lemmy2/arch-expressions.lemmy1 bootstrap/lemmy2/programs.lemmy1 bootstrap/check/lemmy2-programs.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/lemmy2/headers.lemmy1 bootstrap/lemmy2/lines.lemmy1 bootstrap/lemmy2/bodies.lemmy1 bootstrap/lemmy2/arch-expressions.lemmy1 bootstrap/lemmy2/programs.lemmy1 bootstrap/check/lemmy2-programs.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-programs.c: build/lemmy2-programs.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-programs-quick: bootstrap/check/lemmy2-programs-budget.c bootstrap/check/cpu-budget.h build/lemmy2-programs.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-programs-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-core-source.core: $(CORE_ASSEMBLY_SRCS) bootstrap/check/lemmy2-core-source.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(CORE_ASSEMBLY_SRCS) bootstrap/check/lemmy2-core-source.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-core-source.c: build/lemmy2-core-source.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-core-source-quick: bootstrap/check/lemmy2-core-source-budget.c bootstrap/check/cpu-budget.h build/lemmy2-core-source.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-core-source-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-bodies.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/lemmy2/headers.lemmy1 bootstrap/lemmy2/lines.lemmy1 bootstrap/lemmy2/bodies.lemmy1 bootstrap/check/lemmy2-bodies.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/lemmy2/headers.lemmy1 bootstrap/lemmy2/lines.lemmy1 bootstrap/lemmy2/bodies.lemmy1 bootstrap/check/lemmy2-bodies.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-bodies.c: build/lemmy2-bodies.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-bodies-quick: bootstrap/check/lemmy2-bodies-budget.c bootstrap/check/cpu-budget.h build/lemmy2-bodies.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-bodies-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-headers.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/lemmy2/headers.lemmy1 bootstrap/check/lemmy2-headers.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/declarations.lemmy1 bootstrap/lemmy2/headers.lemmy1 bootstrap/check/lemmy2-headers.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-headers.c: build/lemmy2-headers.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-headers-quick: bootstrap/check/lemmy2-headers-budget.c bootstrap/check/cpu-budget.h build/lemmy2-headers.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-headers-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-arch-expressions.core: bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/arch-expressions.lemmy1 bootstrap/check/lemmy2-arch-expressions.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/types.lemmy1 bootstrap/lemmy2/initializers.lemmy1 bootstrap/lemmy2/control.lemmy1 bootstrap/lemmy2/instruction-tables.lemmy1 bootstrap/lemmy2/instructions.lemmy1 bootstrap/lemmy2/arch-expressions.lemmy1 bootstrap/check/lemmy2-arch-expressions.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-arch-expressions.c: build/lemmy2-arch-expressions.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-arch-expressions-quick: bootstrap/check/lemmy2-arch-expressions-budget.c bootstrap/check/cpu-budget.h build/lemmy2-arch-expressions.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-arch-expressions-budget.c build/lemmyi_gen.o -o $@

DATA_SRCS := bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/lemmy2/parser.lemmy1 bootstrap/lemmy2/grammar.lemmy1 bootstrap/lemmy2/data.lemmy1

build/lemmy2-data.core: $(DATA_SRCS) bootstrap/check/lemmy2-data.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(DATA_SRCS) bootstrap/check/lemmy2-data.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-data.c: build/lemmy2-data.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-data-quick: bootstrap/check/lemmy2-data-budget.c bootstrap/check/cpu-budget.h build/lemmy2-data.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-data-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-data-ranges.core: $(DATA_SRCS) bootstrap/check/lemmy2-data-ranges.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(DATA_SRCS) bootstrap/check/lemmy2-data-ranges.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-data-ranges.c: build/lemmy2-data-ranges.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-data-ranges-quick: bootstrap/check/lemmy2-data-ranges-budget.c bootstrap/check/cpu-budget.h build/lemmy2-data-ranges.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-data-ranges-budget.c build/lemmyi_gen.o -o $@

FILE_SRCS := $(filter-out bootstrap/lemmy2/data.lemmy1,$(DATA_SRCS)) bootstrap/lemmy2/files.lemmy1

build/lemmy2-files.core: $(FILE_SRCS) bootstrap/check/lemmy2-files.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(FILE_SRCS) bootstrap/check/lemmy2-files.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-files.c: build/lemmy2-files.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-files-quick: bootstrap/check/lemmy2-files-budget.c bootstrap/check/cpu-budget.h build/lemmy2-files.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-files-budget.c build/lemmyi_gen.o -o $@

DEFINITION_SRCS := bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/lemmy2/parser.lemmy1 bootstrap/lemmy2/grammar.lemmy1 bootstrap/lemmy2/definitions.lemmy1

build/lemmy2-definitions.core: $(DEFINITION_SRCS) bootstrap/check/lemmy2-definitions.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(DEFINITION_SRCS) bootstrap/check/lemmy2-definitions.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-definitions.c: build/lemmy2-definitions.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-definitions-quick: bootstrap/check/lemmy2-definitions-budget.c bootstrap/check/cpu-budget.h build/lemmy2-definitions.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-definitions-budget.c build/lemmyi_gen.o -o $@

BLOCK_SRCS := bootstrap/lemmy2/lexer.lemmy1 bootstrap/lemmy2/tokens.lemmy1 bootstrap/lemmy2/reader.lemmy1 bootstrap/lemmy2/terminals.lemmy1 bootstrap/lemmy2/continuations.lemmy1 bootstrap/lemmy2/parser.lemmy1 bootstrap/lemmy2/grammar.lemmy1 bootstrap/lemmy2/blocks.lemmy1

build/lemmy2-blocks.core: $(BLOCK_SRCS) bootstrap/check/lemmy2-blocks.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(BLOCK_SRCS) bootstrap/check/lemmy2-blocks.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-blocks.c: build/lemmy2-blocks.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-blocks-quick: bootstrap/check/lemmy2-blocks-budget.c bootstrap/check/cpu-budget.h build/lemmy2-blocks.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-blocks-budget.c build/lemmyi_gen.o -o $@

STATEMENT_SRCS := $(BLOCK_SRCS) bootstrap/lemmy2/statements.lemmy1

build/lemmy2-statements.core: $(STATEMENT_SRCS) bootstrap/check/lemmy2-statements.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(STATEMENT_SRCS) bootstrap/check/lemmy2-statements.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-statements.c: build/lemmy2-statements.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-statements-quick: bootstrap/check/lemmy2-statements-budget.c bootstrap/check/cpu-budget.h build/lemmy2-statements.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-statements-budget.c build/lemmyi_gen.o -o $@

POSTFIX_SRCS := $(filter-out bootstrap/lemmy2/blocks.lemmy1,$(BLOCK_SRCS)) bootstrap/lemmy2/postfix.lemmy1

build/lemmy2-postfix.core: $(POSTFIX_SRCS) bootstrap/check/lemmy2-postfix.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(POSTFIX_SRCS) bootstrap/check/lemmy2-postfix.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-postfix.c: build/lemmy2-postfix.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-postfix-quick: bootstrap/check/lemmy2-postfix-budget.c bootstrap/check/cpu-budget.h build/lemmy2-postfix.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-postfix-budget.c build/lemmyi_gen.o -o $@

ATOM_SRCS := $(filter-out bootstrap/lemmy2/blocks.lemmy1,$(BLOCK_SRCS)) bootstrap/lemmy2/atoms.lemmy1

build/lemmy2-atoms.core: $(ATOM_SRCS) bootstrap/check/lemmy2-atoms.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(ATOM_SRCS) bootstrap/check/lemmy2-atoms.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-atoms.c: build/lemmy2-atoms.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-atoms-quick: bootstrap/check/lemmy2-atoms-budget.c bootstrap/check/cpu-budget.h build/lemmy2-atoms.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-atoms-budget.c build/lemmyi_gen.o -o $@

TERM_SRCS := $(filter-out bootstrap/lemmy2/blocks.lemmy1,$(BLOCK_SRCS)) bootstrap/lemmy2/terms.lemmy1

build/lemmy2-terms.core: $(TERM_SRCS) bootstrap/check/lemmy2-terms.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(TERM_SRCS) bootstrap/check/lemmy2-terms.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-terms.c: build/lemmy2-terms.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-terms-quick: bootstrap/check/lemmy2-terms-budget.c bootstrap/check/cpu-budget.h build/lemmy2-terms.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-terms-budget.c build/lemmyi_gen.o -o $@

EXPRESSION_SRCS := $(TERM_SRCS) bootstrap/lemmy2/blocks.lemmy1 bootstrap/lemmy2/statements.lemmy1 bootstrap/lemmy2/postfix.lemmy1 bootstrap/lemmy2/atoms.lemmy1 bootstrap/lemmy2/definitions.lemmy1 bootstrap/lemmy2/data.lemmy1 bootstrap/lemmy2/expressions.lemmy1 bootstrap/lemmy2/match-arms.lemmy1 bootstrap/lemmy2/pattern-graph.lemmy1

build/lemmy2-expressions.core: $(EXPRESSION_SRCS) bootstrap/check/lemmy2-expressions.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(EXPRESSION_SRCS) bootstrap/check/lemmy2-expressions.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-expressions.c: build/lemmy2-expressions.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-expressions-quick: bootstrap/check/lemmy2-expressions-budget.c bootstrap/check/cpu-budget.h build/lemmy2-expressions.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-expressions-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-surface-bodies.core: $(EXPRESSION_SRCS) bootstrap/check/lemmy2-surface-bodies.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(EXPRESSION_SRCS) bootstrap/check/lemmy2-surface-bodies.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-surface-bodies.c: build/lemmy2-surface-bodies.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-surface-bodies-quick: bootstrap/check/lemmy2-surface-bodies-budget.c bootstrap/check/cpu-budget.h build/lemmy2-surface-bodies.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-surface-bodies-budget.c build/lemmyi_gen.o -o $@

build/lemmy2-declaration-graph.core: $(EXPRESSION_SRCS) bootstrap/check/lemmy2-declaration-graph.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(EXPRESSION_SRCS) bootstrap/check/lemmy2-declaration-graph.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-declaration-graph.c: build/lemmy2-declaration-graph.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-declaration-graph-quick: bootstrap/check/lemmy2-declaration-graph-budget.c bootstrap/check/cpu-budget.h build/lemmy2-declaration-graph.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-declaration-graph-budget.c build/lemmyi_gen.o -o $@

FILE_GRAPH_SRCS := $(EXPRESSION_SRCS) bootstrap/lemmy2/files.lemmy1 bootstrap/lemmy2/file-graphs.lemmy1

build/lemmy2-file-graphs.core: $(FILE_GRAPH_SRCS) bootstrap/check/lemmy2-file-arena.lemmy1 bootstrap/check/lemmy2-file-graphs.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(FILE_GRAPH_SRCS) bootstrap/check/lemmy2-file-arena.lemmy1 bootstrap/check/lemmy2-file-graphs.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-file-graphs.c: build/lemmy2-file-graphs.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-file-graphs-quick: bootstrap/check/lemmy2-file-graphs-budget.c bootstrap/check/cpu-budget.h build/lemmy2-file-graphs.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-file-graphs-budget.c build/lemmyi_gen.o -o $@

SHELL_SRCS := bootstrap/lemmy2/shells.lemmy1 bootstrap/lemmy2/shell-enums.lemmy1 bootstrap/lemmy2/shell-values.lemmy1 bootstrap/lemmy2/shell-operators.lemmy1 bootstrap/lemmy2/shell-types.lemmy1 bootstrap/lemmy2/shell-literals.lemmy1 bootstrap/lemmy2/shell-select.lemmy1 bootstrap/lemmy2/shell-conditionals.lemmy1 bootstrap/lemmy2/shell-match.lemmy1 bootstrap/lemmy2/shell-scopes.lemmy1 bootstrap/lemmy2/shell-casts.lemmy1 bootstrap/lemmy2/shell-control.lemmy1 bootstrap/lemmy2/shell-records.lemmy1 bootstrap/lemmy2/shell-assignment.lemmy1

build/lemmy2-shells.core: $(FILE_GRAPH_SRCS) $(SHELL_SRCS) bootstrap/check/lemmy2-file-arena.lemmy1 bootstrap/check/lemmy2-shells.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 build/lemmy1
	cat $(FILE_GRAPH_SRCS) $(SHELL_SRCS) bootstrap/check/lemmy2-file-arena.lemmy1 bootstrap/check/lemmy2-shells.lemmy1 bootstrap/check/lemmy2-stream.lemmy1 | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2-shells.c: build/lemmy2-shells.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmy2-shells-quick: bootstrap/check/lemmy2-shells-budget.c bootstrap/check/cpu-budget.h build/lemmy2-shells.c bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h bootstrap/lemmy0_core_gc.h bootstrap/lemmy0d_rt.h build/lemmyi_gen.o
	$(CC) $(CFLAGS) -DLEM_STDIO -I. bootstrap/check/lemmy2-shells-budget.c build/lemmyi_gen.o -o $@

LEMMY2_SRCS := \
	bootstrap/lemmy2/lexer.lemmy1 \
	bootstrap/lemmy2/tokens.lemmy1 \
	bootstrap/lemmy2/continuations.lemmy1 \
	bootstrap/lemmy2/reader.lemmy1 \
	bootstrap/lemmy2/bl-rt.lemmy1 \
	bootstrap/lemmy2/bl-parse.lemmy1 \
	bootstrap/lemmy2/bl-lower.lemmy1 \
	bootstrap/lemmy2/kernel.lemmy1 \
	bootstrap/lemmy2/io.lemmy1 \
	bootstrap/lemmy2/driver.lemmy1

build/lemmy2.core: $(LEMMY2_SRCS) build/lemmy1
	cat $(LEMMY2_SRCS) | ./build/lemmy1 > $@.tmp
	mv $@.tmp $@

build/lemmy2.c: build/lemmy2.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

ifeq ($(CC_IS_GCC),1)
STAGE2_TIER_ARGS := --cflags "$(BOOTSTRAP_O1) -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT" --cold-cflags "$(BOOTSTRAP_OG) -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT" --cold-threshold 2500 --hot-weight 160
else
STAGE2_TIER_ARGS := --cflags "$(BOOTSTRAP_OG) -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT"
endif

build/lemmy2: build/lemmy2.core build/lemmy0-fast bootstrap/lemmy0_fs.h bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h
	@mkdir -p build/lemmy2_s
	./build/lemmy0-fast build/lemmy2.core -d build/lemmy2_s --shards=48 --build $@ --cc "$(CC)" $(STAGE2_TIER_ARGS) --ldflags "$(LD_FAST)" --core-hdr build/lemmyi_min.h --extra-objs "$(LEMMY0D_RT_FAST_PARTS) $(LEMMYI_MIN_OBJS)"

LEMMYK_SRCS := \
	lemmyc/evidence.lemmy \
	lemmyc/kernel.lemmy \
	lemmyc/lemmyk_main.lemmy

LEMMYC_SRCS := \
	lemmyc/ir.lemmy \
	lemmyc/opt.lemmy \
	lemmyc/elf64.lemmy \
	lemmyc/backend_x86_64_o0.lemmy \
	lemmyc/backend_x86_64.lemmy \
	lemmyc/backend_aarch64.lemmy \
	lemmyc/backend_spirv.lemmy \
	lemmyc/backend_wgsl.lemmy \
	lemmyc/evidence.lemmy \
	lemmyc/kernel.lemmy \
	lemmyc/ast.lemmy \
	lemmyc/lex.lemmy \
	lemmyc/io.lemmy \
	lemmyc/parse.lemmy \
	lemmyc/forms.lemmy \
	lemmyc/check.lemmy \
	lemmyc/prover.lemmy \
	lemmyc/runtime_core.lemmy \
	lemmyc/lower_core.lemmy \
	lemmyc/cli.lemmy \
	lemmyc/main.lemmy

LEMMYI_SRCS := \
	lemmyi/ast.demand \
	lemmyi/layout.demand \
	lemmyi/ops.demand \
	lemmyi/mem.demand \
	lemmyi/step.demand \
	lemmyi/grammar.demand \
	lemmyi/store.demand \
	lemmyi/lemmyi.demand \
	lemmyc/lemmyi_main.lemmy

build/lemmyk1.core: $(LEMMYK_SRCS) build/lemmy2
	./build/lemmy2 lemmyc/lemmyk_main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyk1.c: build/lemmyk1.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmyk1: build/lemmyk1.core build/lemmy0-fast bootstrap/lemmy0_fs.h bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h
	@mkdir -p build/lemmyk1_s
	./build/lemmy0-fast build/lemmyk1.core -d build/lemmyk1_s --shards=48 --build $@ --cc "$(CC)" --cflags "$(STAGE3_CFLAGS) -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT" --cold-cflags "$(STAGE3_COLD_CFLAGS) -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT" --cold-threshold $(STAGE3_COLD_THRESHOLD) --ldflags "$(LD_FAST)" --core-hdr build/lemmyi_min.h --extra-objs "$(LEMMY0D_RT_FAST_PARTS) $(LEMMYI_MIN_OBJS)"

build/lemmyc1.core: $(LEMMYC_SRCS) build/lemmy2
	./build/lemmy2 lemmyc/main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyc1.c: build/lemmyc1.core build/lemmy0-tables
	./build/lemmy0-tables $< -o $@

build/lemmyc1: build/lemmyc1.core build/lemmy0-fast bootstrap/lemmy0_fs.h bootstrap/lemmy0_core_alloc.h bootstrap/lemmy0_core_scalar.h
	@mkdir -p build/lemmyc1_s
	./build/lemmy0-fast build/lemmyc1.core -d build/lemmyc1_s --shards=88 --build $@ --cc "$(CC)" --cflags "$(STAGE3_CFLAGS) -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT" --cold-cflags "$(STAGE3_COLD_CFLAGS) -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT" --cold-threshold $(STAGE3_COLD_THRESHOLD) --hot-weight 165 --ldflags "$(LD_FAST)" --core-hdr build/lemmyi_min.h --extra-objs "$(LEMMY0D_RT_FAST_PARTS) $(LEMMYI_MIN_OBJS)"

# Stage 4: native x86_64 ELF64 compilation via Stage-3 lemmyc1 (zero C99).
# Identical .o basenames under build/stage4/ and build/stage5/ keep ld STT_FILE deterministic.
build/stage4/lemmyk.o: $(LEMMYK_SRCS) build/lemmyc1
	@mkdir -p build/stage4
	./build/lemmyc1 --target=x86_64 --trust=mebro --standalone lemmyc/lemmyk_main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyk2: build/stage4/lemmyk.o
	cd build/stage4 && $(STAGE4_LD) -static lemmyk.o -o ../lemmyk2

build/stage4/lemmyc.o: $(LEMMYC_SRCS) build/lemmyc1
	@mkdir -p build/stage4
	./build/lemmyc1 --target=x86_64 --trust=mebro --standalone lemmyc/main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyc2: build/stage4/lemmyc.o
	cd build/stage4 && $(STAGE4_LD) -static lemmyc.o -o ../lemmyc2

build/stage4/lemmyi.o: $(LEMMYI_SRCS) build/lemmyc1
	@mkdir -p build/stage4
	./build/lemmyc1 --target=x86_64 --trust=mebro --standalone lemmyc/lemmyi_main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyi2: build/stage4/lemmyi.o
	cd build/stage4 && $(STAGE4_LD) -static lemmyi.o -o ../lemmyi2

# Stage 5: forced-knot native x86_64 recompilation via Stage-4 lemmyc2 (zero C99).
build/stage5/lemmyk.o: $(LEMMYK_SRCS) build/lemmyc2
	@mkdir -p build/stage5
	./build/lemmyc2 --target=x86_64 --trust=mebro --standalone lemmyc/lemmyk_main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyk3: build/stage5/lemmyk.o
	cd build/stage5 && $(STAGE4_LD) -static lemmyk.o -o ../lemmyk3

build/stage5/lemmyc.o: $(LEMMYC_SRCS) build/lemmyc2
	@mkdir -p build/stage5
	./build/lemmyc2 --target=x86_64 --trust=mebro --standalone lemmyc/main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyc3: build/stage5/lemmyc.o
	cd build/stage5 && $(STAGE4_LD) -static lemmyc.o -o ../lemmyc3

build/stage5/lemmyi.o: $(LEMMYI_SRCS) build/lemmyc2
	@mkdir -p build/stage5
	./build/lemmyc2 --target=x86_64 --trust=mebro --standalone lemmyc/lemmyi_main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyi3: build/stage5/lemmyi.o
	cd build/stage5 && $(STAGE4_LD) -static lemmyi.o -o ../lemmyi3

LEMMYD_SRCS := \
	lemmyc/ir.lemmy \
	lemmyc/evidence.lemmy \
	lemmyc/kernel.lemmy \
	lemmyc/ast.lemmy \
	lemmyc/lex.lemmy \
	lemmyc/io.lemmy \
	lemmyc/parse.lemmy \
	lemmyc/forms.lemmy \
	lemmyc/check.lemmy \
	lemmyc/prover.lemmy \
	lemmyc/store.lemmy \
	lemmyc/ipc.lemmy \
	lemmyc/vcs.lemmy \
	lemmyc/daemon.lemmy \
	lemmyc/lemmyd_main.lemmy

LEMMY_SRCS := \
	$(filter-out lemmyc/lemmyd_main.lemmy,$(LEMMYD_SRCS)) \
	lemmyc/lemmy_cli.lemmy \
	lemmyc/lemmy_main.lemmy

LEMMYC_JOBS_FLAG := $(if $(JOBS),--jobs=$(JOBS),)

# Native static x86_64 binaries for lemmyd (store daemon) and lemmy (CLI), zero C99 runtime deps.
build/lemmyd.o: $(LEMMYD_SRCS) build/lemmyc2
	@mkdir -p build
	./build/lemmyc2 --target=x86_64 --trust=mebro --opt=O2 --standalone $(LEMMYC_JOBS_FLAG) lemmyc/lemmyd_main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmyd: build/lemmyd.o
	$(STAGE4_LD) -static $< -o $@.tmp
	mv $@.tmp $@

build/lemmy.o: $(LEMMY_SRCS) build/lemmyc2
	@mkdir -p build
	./build/lemmyc2 --target=x86_64 --trust=mebro --opt=O2 --standalone $(LEMMYC_JOBS_FLAG) lemmyc/lemmy_main.lemmy -o $@.tmp
	mv $@.tmp $@

build/lemmy: build/lemmy.o
	$(STAGE4_LD) -static $< -o $@.tmp
	mv $@.tmp $@

build/budget-probe: bootstrap/check/budget-probe.c bootstrap/check/cpu-budget.h
	@mkdir -p build
	$(CC) $(CFLAGS) bootstrap/check/budget-probe.c -o $@

check: all build/lemmy2-shells-quick build/lemmy2-file-graphs-quick build/lemmy2-files-quick build/lemmy2-data-ranges-quick build/lemmy2-declaration-graph-quick build/lemmy2-surface-bodies-quick build/lemmy2-expressions-quick build/lemmy2-terms-quick build/lemmy2-atoms-quick build/lemmy2-postfix-quick build/lemmy2-statements-quick build/lemmy2-blocks-quick build/lemmy2-definitions-quick build/lemmy2-data-quick build/lemmy0-front-quick build/lemmy0-tables-quick build/lemmy0-native-quick build/lemmy0-sanitized build/budget-probe build/lemmy1-quick build/lemmy0-quick build/lemmy0-scoped build/lemmy2-lex-quick build/lemmy2-read-quick build/lemmy2-types-quick build/lemmy2-initializers-quick build/lemmy2-declarations-quick build/lemmy2-control-quick build/lemmy2-instructions-quick build/lemmy2-arch-expressions-quick build/lemmy2-headers-quick build/lemmy2-bodies-quick build/lemmy2-programs-quick build/lemmy2-patterns-quick build/lemmy2-terminals-quick build/lemmy2-parser-quick build/lemmy2-parse-graph-quick build/lemmy2-continuations-quick build/lemmy2-core-source-quick
	sh bootstrap/check/demands.sh

check-streams: all
	CC="$(CC)" sh bootstrap/check/streams.sh

check-lemmy2: build/lemmy2 build/lemmy0-tables build/lemmyi_gen.o
	CC="$(CC)" sh bootstrap/check/lemmy2-fs.sh

check-lemmy2-bl: build/lemmy1 build/lemmy0-tables build/lemmyi_gen.o
	CC="$(CC)" sh bootstrap/check/lemmy2-bl.sh

check-lemmy2-kernel: build/lemmy1 build/lemmy0 build/lemmy0d build/lemmyi_gen.o
	CC="$(CC)" sh bootstrap/check/lemmy2-kernel.sh

check-lemmyc-kernel: build/lemmy0d
	CC="$(CC)" sh lemmyc/check/kernel.sh

check-lemmyc-backends: build/lemmy0d
	CC="$(CC)" sh lemmyc/check/backends.sh

check-lemmyc-frontend: build/lemmy0d
	CC="$(CC)" sh lemmyc/check/frontend.sh

check-fv: build/lemmyc2 build/lemmyk2
	LD="$(STAGE4_LD)" LEMMYC_BIN="$(CURDIR)/build/lemmyc2" LEMMYK_BIN="$(CURDIR)/build/lemmyk2" sh lemmyc/check/fv.sh

check-prover-cic: build/lemmyc2 build/lemmyk2
	LEMMYC_BIN="$(CURDIR)/build/lemmyc2" LEMMYK_BIN="$(CURDIR)/build/lemmyk2" sh lemmyc/check/prover_cic.sh

check-proofs: build/lemmyc2 build/lemmyk2
	LEMMYC_BIN="$(CURDIR)/build/lemmyc2" LEMMYK_BIN="$(CURDIR)/build/lemmyk2" sh lemmyc/check/proofs.sh

check-safety: build/lemmyc2 build/lemmyk2
	LD="$(STAGE4_LD)" LEMMYC_BIN="$(CURDIR)/build/lemmyc2" LEMMYK_BIN="$(CURDIR)/build/lemmyk2" sh lemmyc/check/safety.sh

check-refinement: build/lemmy2 build/lemmy0-fast build/lemmyc2 build/lemmyk2
	LD="$(STAGE4_LD)" LEMMYC_BIN="$(CURDIR)/build/lemmyc2" LEMMYK_BIN="$(CURDIR)/build/lemmyk2" sh lemmyc/check/refinement.sh

check-daemon: build/lemmyd build/lemmy
	LD="$(STAGE4_LD)" LEMMYD_BIN="$(CURDIR)/build/lemmyd" LEMMY_BIN="$(CURDIR)/build/lemmy" sh lemmyc/check/daemon.sh

check-stage3: build/lemmyk1 build/lemmyc1 build/lemmy0-tables
	CC="$(CC)" sh bootstrap/check/stage3.sh

check-stage45: build/lemmyk2 build/lemmyc2 build/lemmyi2 build/lemmyk3 build/lemmyc3 build/lemmyi3 build/lemmy0-tables
	CC="$(CC)" LD="$(STAGE4_LD)" sh bootstrap/check/stage45.sh

FUZZ_ARGS ?= --time 10

build/fuzz/fuzz_%: lemmyc/fuzz/run_%.lemmy lemmyc/fuzz/target_%.lemmy lemmyc/fuzz.lemmy build/lemmyc2
	@mkdir -p build/fuzz
	./build/lemmyc2 --target=x86_64 --trust=mebro --standalone --coverage $< -o $@.o.tmp
	mv $@.o.tmp $@.o
	$(STAGE4_LD) -static $@.o -o $@

check-fuzz: build/lemmyc2
	LD="$(STAGE4_LD)" LEMMYC_BIN="./build/lemmyc2" sh lemmyc/check/fuzz.sh

fuzz-demo: build/fuzz/fuzz_demo
	./build/fuzz/fuzz_demo --corpus build/fuzz/demo/corpus --crashes build/fuzz/demo/crashes --stop-on-crash $(FUZZ_ARGS)

fuzz-lemmyk: build/fuzz/fuzz_lemmyk
	./build/fuzz/fuzz_lemmyk --corpus build/fuzz/lemmyk/corpus --crashes build/fuzz/lemmyk/crashes $(FUZZ_ARGS)

fuzz-frontend: build/fuzz/fuzz_frontend
	./build/fuzz/fuzz_frontend --corpus build/fuzz/frontend/corpus --crashes build/fuzz/frontend/crashes $(FUZZ_ARGS)

fuzz-pipeline: build/fuzz/fuzz_pipeline
	./build/fuzz/fuzz_pipeline --corpus build/fuzz/pipeline/corpus --crashes build/fuzz/pipeline/crashes $(FUZZ_ARGS)

clean:
	rm -rf build
