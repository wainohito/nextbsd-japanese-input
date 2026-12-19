# Build on the NextBSD VM. ANTHY points at an anthy-unicode prefix
# (FreeBSD 15 package contents): include/anthy-unicode-1.0, lib.
ANTHY ?= $(HOME)/Library/NBIME/engines/anthy
CFLAGS += -O2 -Wall -I$(ANTHY)/include/anthy-unicode-1.0
LDFLAGS += -L$(ANTHY)/lib -Wl,-rpath,$(ANTHY)/lib
LDLIBS += -lanthy-unicode -lanthydic-unicode -lpthread

nbime-anthy: nbime-anthy.c
	$(CC) $(CFLAGS) -o $@ nbime-anthy.c $(LDFLAGS) $(LDLIBS)

clean:
	rm -f nbime-anthy
