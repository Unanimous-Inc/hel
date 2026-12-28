# hel -- a confined, resumable JavaScript runtime, as a tandem package.
#
#   make          build bin/hel
#   make test     the tandem cases in tests/ and the cross-process resume proof
#   make test262  vendor the pinned test262 subset and print the table (needs a checkout)
#   make fmt      the compiler's formatter over every source file
#
# On a shared host, `make LOCK=/tmp/some.lock` serialises every compile behind that lock.

TANDEM ?= tandem
HEL    ?= ./bin/hel
LOCK   ?=
SOURCES := $(wildcard src/*.tdm) $(wildcard tests/*.tdm)
LOCKED  = $(if $(LOCK),flock -w 1800 $(LOCK),)

.PHONY: all build test test262 fmt clean

all: build

build: bin/hel

bin/hel: $(SOURCES)
	@mkdir -p bin
	$(LOCKED) $(TANDEM) build src/main.tdm -o bin/hel

test: bin/hel
	@for file in tests/*.tdm; do \
	  printf '%s ... ' "$$file"; \
	  $(LOCKED) $(TANDEM) run "$$file" >/dev/null 2>&1 || { printf 'FAIL\n'; exit 1; }; \
	  printf 'ok (%s)\n' "$$(basename $$file)"; \
	done
	sh tests/packages.sh
	sh tests/dependencies.sh
	sh tests/cross-process.sh
	@printf 'all tests ok\n'

test262: bin/hel
	@sh script/test262.sh

fmt:
	@for file in $(SOURCES); do $(TANDEM) fmt "$$file" >/dev/null; done

clean:
	rm -rf bin test262/cases
