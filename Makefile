# hel -- a confined, resumable JavaScript runtime, as a tandem package.
#
#   make          build bin/hel
#   make test     the tandem cases in tests/ and the cross-process resume proof
#   make test262  vendor the pinned test262 subset and print the table (needs a checkout)
#   make fmt      the compiler's formatter over every source file

TANDEM ?= tandem
HEL    ?= ./bin/hel
SOURCES := $(wildcard src/*.tdm) $(wildcard tests/*.tdm)

# A host whose clang and llvm-link are different LLVM majors cannot read the merged bitcode tandem
# builds; hiding llvm-link makes the compiler link the runtime's objects instead. Set NOLINK=1 to
# prepend such a directory to PATH.
NOLINK ?= 0
ifeq ($(NOLINK),1)
EXPORT := PATH=$(CURDIR)/script/nolink:$(PATH)
else
EXPORT := PATH=$(PATH)
endif

.PHONY: all build test test262 fmt clean

all: build

build: bin/hel

bin/hel: $(SOURCES)
	@mkdir -p bin
	$(EXPORT) flock -w 1800 /tmp/capy-heavy.lock -c '$(TANDEM) build src/main.tdm -o bin/hel'

test: bin/hel
	@for file in tests/*.tdm; do \
	  printf '%s ... ' "$$file"; \
	  $(TANDEM) run "$$file" >/dev/null 2>&1 || { printf 'FAIL\n'; exit 1; }; \
	  printf 'ok (%s)\n' "$$(basename $$file)"; \
	done
	sh tests/cross-process.sh
	@printf 'all tests ok\n'

test262: bin/hel
	@sh script/test262.sh

fmt:
	@for file in $(SOURCES); do $(TANDEM) fmt "$$file" >/dev/null; done

clean:
	rm -rf bin test262/cases
