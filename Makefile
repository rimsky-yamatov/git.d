ifeq ($(origin DC),undefined)
DC := ldc2
endif
LIBS = -L-lz
SOURCES = $(shell find source -name '*.d' | sort)

all: gitd

gitd: $(SOURCES)
	$(DC) -O2 -Isource -of=$@ $(SOURCES) $(LIBS)

clean:
	rm -f gitd gitd-test *.o

.PHONY: all clean

gitd-test: $(SOURCES)
	$(DC) -g -unittest -Isource -of=$@ $(SOURCES) $(LIBS)

unit: gitd-test
	./gitd-test --DRT-testmode=test-only

.PHONY: unit

test: gitd unit
	sh tests/run.sh

.PHONY: test
