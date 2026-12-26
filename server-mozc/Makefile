# nbime-mozc needs nothing but the base system to build. To run, it needs
# a mozc_server (FreeBSD's japanese/mozc-server), named with -m.
CFLAGS += -O2 -Wall
LDLIBS += -lpthread

nbime-mozc: nbime-mozc.c
	$(CC) $(CFLAGS) -o $@ nbime-mozc.c $(LDFLAGS) $(LDLIBS)

clean:
	rm -f nbime-mozc
