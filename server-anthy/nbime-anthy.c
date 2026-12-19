/*
 * nbime-anthy: anthy-unicode conversion server for NBInputMethod (prototype).
 * Protocol: see ../PROTOCOL.md
 *
 * usage: nbime-anthy -c CONFFILE -d ANTHYDIR [-s SOCKET]
 */
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <anthy/anthy.h>
#include <anthy/dicutil.h>

#define MAX_LINE	8192
#define MAX_CANDS	9
#define SEG_ALTS	4

static pthread_mutex_t engine_lock = PTHREAD_MUTEX_INITIALIZER;
static anthy_context_t ac;

struct buf { char *p; size_t len, cap; };

static void
buf_add(struct buf *b, const char *s)
{
	size_t n = strlen(s);
	if (b->len + n + 1 > b->cap) {
		b->cap = (b->len + n + 1) * 2;
		b->p = realloc(b->p, b->cap);
	}
	memcpy(b->p + b->len, s, n + 1);
	b->len += n;
}

static int
has_cand(char **c, int n, const char *s)
{
	for (int i = 0; i < n; i++)
		if (strcmp(c[i], s) == 0)
			return 1;
	return 0;
}

/* Builds whole-reading candidates: the best path first, then variants
   that change one segment to one of its next SEG_ALTS candidates. */
static int
convert(const char *kana, char **out, int max)
{
	struct anthy_conv_stat cs;
	int n = 0;

	if (anthy_set_string(ac, kana) != 0)
		return 0;
	anthy_get_stat(ac, &cs);
	int nseg = cs.nr_segment;
	if (nseg <= 0)
		return 0;

	for (int variant = -1; variant < nseg && n < max; variant++) {
		int alts = 1;
		if (variant >= 0) {
			struct anthy_segment_stat ss;
			anthy_get_segment_stat(ac, variant, &ss);
			alts = ss.nr_candidate < SEG_ALTS + 1 ? ss.nr_candidate : SEG_ALTS + 1;
		}
		for (int a = (variant >= 0 ? 1 : 0); a < alts && n < max; a++) {
			struct buf b = { 0 };
			buf_add(&b, "");
			for (int s = 0; s < nseg; s++) {
				char seg[1024];
				int k = (s == variant) ? a : 0;
				if (anthy_get_segment(ac, s, k, seg, sizeof seg) < 0)
					seg[0] = '\0';
				buf_add(&b, seg);
			}
			if (b.len > 0 && !has_cand(out, n, b.p))
				out[n++] = b.p;
			else
				free(b.p);
		}
	}
	if (n < max && !has_cand(out, n, kana))
		out[n++] = strdup(kana);
	return n;
}

#define MAX_SEG_CANDS	30

/* Number of characters in a UTF-8 string. */
static int
u8len(const char *s)
{
	int n = 0;
	for (; *s; s++)
		if ((*s & 0xC0) != 0x80)
			n++;
	return n;
}

/* One segment's reading and candidates as a reply line:
   reading TAB cand1 TAB cand2 ... */
static void
segment_line(struct buf *b, int i)
{
	struct anthy_segment_stat ss;
	char text[1024];

	anthy_get_segment_stat(ac, i, &ss);
	if (anthy_get_segment(ac, i, NTH_UNCONVERTED_CANDIDATE, text, sizeof text) < 0)
		text[0] = '\0';
	buf_add(b, text);
	int n = ss.nr_candidate < MAX_SEG_CANDS ? ss.nr_candidate : MAX_SEG_CANDS;
	for (int k = 0; k < n; k++) {
		if (anthy_get_segment(ac, i, k, text, sizeof text) < 0)
			continue;
		buf_add(b, "\t");
		buf_add(b, text);
	}
	buf_add(b, "\n");
}

/* SEGMENT: kana split into segments, the first ones forced to the
   lengths in `fixed` ("3,2"); every segment with all its candidates. */
static void
do_segment(struct buf *b, const char *kana, const char *fixed)
{
	struct anthy_conv_stat cs;
	char head[32];

	if (anthy_set_string(ac, kana) != 0) {
		buf_add(b, "OK\t0\n");
		return;
	}
	int i = 0;
	for (const char *p = fixed; p && *p; i++) {
		int want = atoi(p);
		anthy_get_stat(ac, &cs);
		if (i >= cs.nr_segment)
			break;
		struct anthy_segment_stat ss;
		anthy_get_segment_stat(ac, i, &ss);
		if (want > 0 && want != ss.seg_len)
			anthy_resize_segment(ac, i, want - ss.seg_len);
		p = strchr(p, ',');
		if (p)
			p++;
	}
	anthy_get_stat(ac, &cs);
	snprintf(head, sizeof head, "OK\t%d\n", cs.nr_segment);
	buf_add(b, head);
	for (i = 0; i < cs.nr_segment; i++)
		segment_line(b, i);
}

/* CANDIDATES: every candidate for a reading taken as one segment. */
static void
do_candidates(struct buf *b, const char *reading)
{
	struct anthy_conv_stat cs;
	struct anthy_segment_stat ss;
	char text[1024];
	char head[32];

	if (anthy_set_string(ac, reading) != 0) {
		buf_add(b, "OK\t0\n");
		return;
	}
	anthy_get_stat(ac, &cs);
	anthy_get_segment_stat(ac, 0, &ss);
	int total = u8len(reading);
	if (cs.nr_segment > 1 || ss.seg_len != total)
		anthy_resize_segment(ac, 0, total - ss.seg_len);
	anthy_get_segment_stat(ac, 0, &ss);
	int n = ss.nr_candidate < MAX_SEG_CANDS ? ss.nr_candidate : MAX_SEG_CANDS;
	struct buf body = { 0 };
	buf_add(&body, "");
	int count = 0;
	for (int k = 0; k < n; k++) {
		if (anthy_get_segment(ac, 0, k, text, sizeof text) < 0)
			continue;
		buf_add(&body, text);
		buf_add(&body, "\n");
		count++;
	}
	snprintf(head, sizeof head, "OK\t%d\n", count);
	buf_add(b, head);
	buf_add(b, body.p);
	free(body.p);
}

static int
read_line(int fd, char *line, size_t cap)
{
	size_t n = 0;
	while (n + 1 < cap) {
		char c;
		ssize_t r = read(fd, &c, 1);
		if (r <= 0)
			return -1;
		if (c == '\n')
			break;
		line[n++] = c;
	}
	line[n] = '\0';
	return (int)n;
}

static void
write_all(int fd, const char *s)
{
	size_t n = strlen(s);
	while (n > 0) {
		ssize_t w = write(fd, s, n);
		if (w <= 0)
			return;
		s += w;
		n -= w;
	}
}

/* ---- the user dictionary ----
   ~/Library/NBIME/userdict.tsv: reading TAB word TAB kind. anthy keeps
   words in its own private dictionary, so the ones this server put there
   are listed in ~/Library/NBIME/anthy-userdict.applied, and taken out
   (frequency 0) before the file's are put in. */

static const char *
anthy_wtype(const char *kind)
{
	if (kind && strcmp(kind, "人名") == 0)
		return "#JN";
	if (kind && strcmp(kind, "地名") == 0)
		return "#CN";
	return "#T35";			/* noun */
}

static void
apply_tsv(const char *path, int freq, FILE *record)
{
	FILE *f = fopen(path, "r");
	char line[1024];

	if (f == NULL)
		return;
	while (fgets(line, sizeof line, f) != NULL) {
		line[strcspn(line, "\n")] = '\0';
		if (line[0] == '#' || line[0] == '\0')
			continue;
		char *word = strchr(line, '\t');
		if (word == NULL)
			continue;
		*word++ = '\0';
		char *kind = strchr(word, '\t');
		if (kind)
			*kind++ = '\0';
		if (line[0] == '\0' || word[0] == '\0')
			continue;
		anthy_priv_dic_add_entry(line, word, anthy_wtype(kind), freq);
		if (record)
			fprintf(record, "%s\t%s\t%s\n", line, word, kind ? kind : "");
	}
	fclose(f);
}

static void
load_userdict(void)
{
	const char *home = getenv("HOME");
	char dict[1024], applied[1024], tmp[1100];

	if (home == NULL)
		return;
	snprintf(dict, sizeof dict, "%s/Library/NBIME/userdict.tsv", home);
	snprintf(applied, sizeof applied, "%s/Library/NBIME/anthy-userdict.applied", home);
	snprintf(tmp, sizeof tmp, "%s.tmp", applied);

	anthy_dic_util_init();
	anthy_dic_util_set_encoding(ANTHY_UTF8_ENCODING);
	apply_tsv(applied, 0, NULL);		/* out with the old */
	FILE *record = fopen(tmp, "w");
	apply_tsv(dict, 500, record);
	if (record) {
		fclose(record);
		rename(tmp, applied);
	}
	anthy_dic_util_quit();
	/* A new context sees the private dictionary as it is now. */
	if (ac)
		anthy_release_context(ac);
	ac = anthy_create_context();
	anthy_context_set_encoding(ac, ANTHY_UTF8_ENCODING);
}

static void *
serve(void *arg)
{
	int fd = (int)(intptr_t)arg;
	char *line = malloc(MAX_LINE);

	while (read_line(fd, line, MAX_LINE) >= 0) {
		if (strcmp(line, "PING") == 0) {
			write_all(fd, "OK\tanthy\n");
		} else if (strcmp(line, "USERDICT") == 0) {
			pthread_mutex_lock(&engine_lock);
			load_userdict();
			pthread_mutex_unlock(&engine_lock);
			write_all(fd, "OK\n");
		} else if (strncmp(line, "CONVERT\t", 8) == 0) {
			char *ctx = line + 8;
			char *kana = strchr(ctx, '\t');
			if (kana == NULL) {
				write_all(fd, "ERR\tbad request\n");
				continue;
			}
			*kana++ = '\0';
			char *cands[MAX_CANDS];
			pthread_mutex_lock(&engine_lock);
			int n = convert(kana, cands, MAX_CANDS);
			pthread_mutex_unlock(&engine_lock);
			char head[32];
			snprintf(head, sizeof head, "OK\t%d\n", n);
			struct buf b = { 0 };
			buf_add(&b, head);
			for (int i = 0; i < n; i++) {
				buf_add(&b, cands[i]);
				buf_add(&b, "\n");
				free(cands[i]);
			}
			write_all(fd, b.p);
			free(b.p);
		} else if (strncmp(line, "SEGMENT\t", 8) == 0
		    || strncmp(line, "CANDIDATES\t", 11) == 0) {
			int seg = line[0] == 'S';
			char *ctx = strchr(line, '\t') + 1;
			char *kana = strchr(ctx, '\t');
			if (kana == NULL) {
				write_all(fd, "ERR\tbad request\n");
				continue;
			}
			*kana++ = '\0';
			char *fixed = strchr(kana, '\t');
			if (fixed)
				*fixed++ = '\0';
			struct buf b = { 0 };
			buf_add(&b, "");
			pthread_mutex_lock(&engine_lock);
			if (seg)
				do_segment(&b, kana, fixed);
			else
				do_candidates(&b, kana);
			pthread_mutex_unlock(&engine_lock);
			write_all(fd, b.p);
			free(b.p);
		} else {
			write_all(fd, "ERR\tunknown command\n");
		}
	}
	free(line);
	close(fd);
	return NULL;
}

int
main(int argc, char **argv)
{
	const char *conf = NULL, *dir = NULL;
	char sock[sizeof(((struct sockaddr_un *)0)->sun_path)];
	int ch;

	sock[0] = '\0';
	while ((ch = getopt(argc, argv, "c:d:s:")) != -1) {
		switch (ch) {
		case 'c': conf = optarg; break;
		case 'd': dir = optarg; break;
		case 's': strlcpy(sock, optarg, sizeof sock); break;
		default:
			fprintf(stderr, "usage: nbime-anthy -c CONF -d ANTHYDIR [-s SOCKET]\n");
			return 2;
		}
	}
	if (sock[0] == '\0') {
		char d[64];
		snprintf(d, sizeof d, "/tmp/nbime-%u", (unsigned)getuid());
		mkdir(d, 0700);
		snprintf(sock, sizeof sock, "%s/anthy.sock", d);
	}

	if (conf)
		anthy_conf_override("CONFFILE", conf);
	if (dir)
		anthy_conf_override("ANTHYDIR", dir);
	if (anthy_init() != 0) {
		fprintf(stderr, "nbime-anthy: anthy_init failed\n");
		return 1;
	}
	load_userdict();

	signal(SIGPIPE, SIG_IGN);
	int ls = socket(AF_UNIX, SOCK_STREAM, 0);
	struct sockaddr_un sa = { .sun_family = AF_UNIX };
	strlcpy(sa.sun_path, sock, sizeof sa.sun_path);
	unlink(sock);
	if (bind(ls, (struct sockaddr *)&sa, sizeof sa) != 0 || listen(ls, 16) != 0) {
		fprintf(stderr, "nbime-anthy: %s: %s\n", sock, strerror(errno));
		return 1;
	}
	chmod(sock, 0600);
	fprintf(stderr, "nbime-anthy: listening on %s\n", sock);

	for (;;) {
		int fd = accept(ls, NULL, NULL);
		if (fd < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		pthread_t t;
		pthread_create(&t, NULL, serve, (void *)(intptr_t)fd);
		pthread_detach(t);
	}
	return 0;
}
