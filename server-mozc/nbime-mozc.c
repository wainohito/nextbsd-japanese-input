/*
 * nbime-mozc: Mozc for NBInputMethod. Protocol: see ../PROTOCOL.md
 *
 * usage: nbime-mozc -m MOZC_SERVER [-s SOCKET]
 *
 * Mozc's own server does the converting. This program starts it, and turns
 * each SEGMENT or CANDIDATES into the keys a person would press in a Mozc
 * session: the reading, Space, Shift and the arrows for the segments'
 * lengths. Mozc's messages are protocol buffers (src/protocol/commands.proto)
 * and only a few of their fields are needed, so they are written and read
 * here by hand, without the protobuf library.
 *
 * The mozc_server is this program's alone: its files are in
 * ~/Library/NBIME/mozc, apart from another Mozc's. It keeps no history: what
 * the user chooses is learned by NBInputMethod, for every engine alike.
 */
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define MAX_LINE	8192
#define MAX_SEGS	128
#define MAX_CANDS	30

static pthread_mutex_t engine_lock = PTHREAD_MUTEX_INITIALIZER;
static const char *mozc_path;
static char home[600], profile[700];
static pid_t mozc_pid;

/* ---- bytes ---- */

struct buf { char *p; size_t len, cap; };

static void
buf_put(struct buf *b, const void *s, size_t n)
{
	if (b->len + n + 1 > b->cap) {
		b->cap = (b->len + n + 1) * 2;
		b->p = realloc(b->p, b->cap);
		if (b->p == NULL)
			abort();
	}
	memcpy(b->p + b->len, s, n);
	b->len += n;
	b->p[b->len] = '\0';
}

static void buf_add(struct buf *b, const char *s) { buf_put(b, s, strlen(s)); }

static int
u8len(const char *s)
{
	int n = 0;
	for (; *s; s++)
		if ((*s & 0xC0) != 0x80)
			n++;
	return n;
}

/* ---- protocol buffers ---- */

static void
pb_varint(struct buf *b, uint64_t v)
{
	do {
		unsigned char c = v & 0x7f;
		v >>= 7;
		if (v)
			c |= 0x80;
		buf_put(b, &c, 1);
	} while (v);
}

static void
pb_int(struct buf *b, int field, uint64_t v)
{
	pb_varint(b, (uint64_t)field << 3);
	pb_varint(b, v);
}

static void
pb_bytes(struct buf *b, int field, const void *s, size_t n)
{
	pb_varint(b, (uint64_t)field << 3 | 2);
	pb_varint(b, n);
	buf_put(b, s, n);
}

static void pb_str(struct buf *b, int field, const char *s) { pb_bytes(b, field, s, strlen(s)); }

static void
pb_msg(struct buf *b, int field, struct buf *m)
{
	pb_bytes(b, field, m->p ? m->p : "", m->len);
	free(m->p);
	memset(m, 0, sizeof *m);
}

struct pb { const unsigned char *p, *end; };

static int
get_varint(struct pb *r, uint64_t *v)
{
	*v = 0;
	for (int shift = 0; shift < 64 && r->p < r->end; shift += 7) {
		unsigned char c = *r->p++;
		*v |= (uint64_t)(c & 0x7f) << shift;
		if (!(c & 0x80))
			return 1;
	}
	return 0;
}

/* The next field. For bytes, sub is what's inside; for the start of a group
   (wire type 3) the fields that follow are the group's, up to type 4. */
static int
get_field(struct pb *r, int *field, int *type, uint64_t *v, struct pb *sub)
{
	uint64_t tag;
	if (r->p >= r->end || !get_varint(r, &tag))
		return 0;
	*field = (int)(tag >> 3);
	*type = tag & 7;
	switch (*type) {
	case 0:
		return get_varint(r, v);
	case 1:
	case 5: {
		int n = *type == 1 ? 8 : 4;
		if (r->end - r->p < n)
			return 0;
		r->p += n;
		return 1;
	}
	case 2:
		if (!get_varint(r, v) || *v > (uint64_t)(r->end - r->p))
			return 0;
		sub->p = r->p;
		sub->end = r->p + *v;
		r->p += *v;
		return 1;
	case 3:
	case 4:
		return 1;
	}
	return 0;
}

static char *
pb_dup(struct pb *s)
{
	char *t = strndup((const char *)s->p, s->end - s->p);
	/* These end a field or a line in our protocol. */
	for (char *q = t; q && *q; q++)
		if (*q == '\t' || *q == '\n' || *q == '\r')
			*q = ' ';
	return t;
}

/* ---- Mozc's messages ---- */

enum { CREATE_SESSION = 1, DELETE_SESSION = 2, SEND_KEY = 3, SET_CONFIG = 7,
       SHUTDOWN = 9, NO_OPERATION = 14, RELOAD_AND_WAIT = 15 };
enum { KEY_SPACE = 4, KEY_LEFT = 6, KEY_RIGHT = 7 };
enum { MOD_SHIFT = 4 };
enum { POS_NOUN = 1, POS_PERSON = 5, POS_PLACE = 9 };	/* UserDictionary.PosType */

struct output {
	uint64_t id;
	int error;
	int nseg;
	int focus;			/* the highlighted segment, or -1 */
	char *key[MAX_SEGS], *value[MAX_SEGS];
	int ncand;
	char *cand[MAX_CANDS];		/* the focused segment's */
};

static void
output_free(struct output *o)
{
	for (int i = 0; i < o->nseg; i++) {
		free(o->key[i]);
		free(o->value[i]);
	}
	for (int i = 0; i < o->ncand; i++)
		free(o->cand[i]);
	memset(o, 0, sizeof *o);
	o->focus = -1;
}

static void
read_preedit(struct pb r, struct output *o)
{
	int f, t, in = 0;
	uint64_t v;
	struct pb s;
	while (get_field(&r, &f, &t, &v, &s)) {
		if (t == 3 && f == 2 && o->nseg < MAX_SEGS) {
			in = 1;
			o->key[o->nseg] = o->value[o->nseg] = NULL;
		} else if (t == 4 && in) {
			int i = o->nseg++;
			in = 0;
			if (o->value[i] == NULL)
				o->value[i] = strdup("");
			if (o->key[i] == NULL)
				o->key[i] = strdup(o->value[i]);
		} else if (in && f == 3 && t == 0 && v == 2) {
			o->focus = o->nseg;
		} else if (in && f == 4 && t == 2) {
			free(o->value[o->nseg]);
			o->value[o->nseg] = pb_dup(&s);
		} else if (in && f == 6 && t == 2) {
			free(o->key[o->nseg]);
			o->key[o->nseg] = pb_dup(&s);
		}
	}
	if (in) {			/* cut short: drop it */
		free(o->key[o->nseg]);
		free(o->value[o->nseg]);
	}
}

static void
read_candidates(struct pb r, struct output *o)
{
	int f, t;
	uint64_t v;
	struct pb word, s;
	while (o->ncand < MAX_CANDS && get_field(&r, &f, &t, &v, &word)) {
		if (f != 2 || t != 2)
			continue;
		char *text = NULL;
		while (get_field(&word, &f, &t, &v, &s))
			if (f == 4 && t == 2) {
				free(text);
				text = pb_dup(&s);
			}
		int have = text == NULL || *text == '\0';
		for (int i = 0; i < o->ncand && !have; i++)
			have = strcmp(o->cand[i], text) == 0;
		if (have)
			free(text);
		else
			o->cand[o->ncand++] = text;
	}
}

static void
read_output(struct buf *b, struct output *o)
{
	struct pb r = { (unsigned char *)b->p, (unsigned char *)b->p + b->len }, s;
	int f, t;
	uint64_t v;
	output_free(o);
	while (get_field(&r, &f, &t, &v, &s)) {
		if (f == 1 && t == 0)
			o->id = v;
		else if (f == 11 && t == 0)
			o->error = (int)v;
		else if (f == 5 && t == 2)
			read_preedit(s, o);
		else if (f == 14 && t == 2)
			read_candidates(s, o);
	}
}

/* ---- the connection: one request each, the end marked by half-closing ---- */

/* The socket's name has a key in it, which mozc_server puts in
   .session.ipc (ipc/ipc.proto). */
static int
mozc_address(struct sockaddr_un *sa)
{
	char path[800], data[512], *key = NULL;
	snprintf(path, sizeof path, "%s/.session.ipc", profile);
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return 0;
	ssize_t n = read(fd, data, sizeof data);
	close(fd);
	if (n <= 0)
		return 0;
	struct pb r = { (unsigned char *)data, (unsigned char *)data + n }, s;
	int f, t;
	uint64_t v;
	while (get_field(&r, &f, &t, &v, &s))
		if (f == 1 && t == 2) {
			free(key);
			key = pb_dup(&s);
		}
	if (key == NULL)
		return 0;
	memset(sa, 0, sizeof *sa);
	sa->sun_family = AF_UNIX;
	snprintf(sa->sun_path, sizeof sa->sun_path, "/tmp/.mozc.%s.session", key);
	free(key);
	return 1;
}

static int
mozc_call_once(struct buf *req, struct buf *reply)
{
	struct sockaddr_un sa;
	if (!mozc_address(&sa))
		return 0;
	int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	struct timeval tv = { 5, 0 };
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
	setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
	uid_t uid;
	gid_t gid;
	if (connect(fd, (struct sockaddr *)&sa, sizeof sa) != 0
	    || getpeereid(fd, &uid, &gid) != 0 || uid != geteuid()) {
		close(fd);
		return 0;
	}
	for (size_t off = 0; off < req->len; ) {
		ssize_t w = send(fd, req->p + off, req->len - off, MSG_NOSIGNAL);
		if (w <= 0) {
			close(fd);
			return 0;
		}
		off += w;
	}
	shutdown(fd, SHUT_WR);
	char tmp[16384];
	ssize_t n;
	reply->len = 0;
	while ((n = read(fd, tmp, sizeof tmp)) > 0)
		buf_put(reply, tmp, n);
	close(fd);
	return n == 0;
}

static void
start_mozc(void)
{
	if (mozc_pid > 0) {
		if (waitpid(mozc_pid, NULL, WNOHANG) == 0)
			return;			/* it's there, perhaps starting */
	}
	mozc_pid = fork();
	if (mozc_pid == 0) {
		setenv("HOME", home, 1);
		setenv("XDG_CONFIG_HOME", home, 1);
		execl(mozc_path, "mozc_server", (char *)NULL);
		_exit(127);
	}
}

static int send_config(void);

/* Sends one Input; 0 when Mozc can't be reached, even after starting it. */
static int
mozc_call(struct buf *req, struct output *o)
{
	struct buf reply = { 0 };
	int ok = mozc_call_once(req, &reply);
	if (ok)
		read_output(&reply, o);
	free(reply.p);
	return ok;
}

static int
mozc_ready(void)
{
	struct output o = { 0 };
	struct buf b = { 0 };
	int ok = 0;
	pb_int(&b, 1, NO_OPERATION);
	ok = mozc_pid > 0 && waitpid(mozc_pid, NULL, WNOHANG) == 0 && mozc_call(&b, &o);
	if (!ok) {
		if (mozc_pid > 0 && kill(mozc_pid, 0) != 0)
			mozc_pid = 0;
		start_mozc();
		for (int i = 0; i < 100 && !ok; i++) {
			usleep(50000);
			ok = mozc_call(&b, &o);
		}
		if (ok)
			send_config();
	}
	free(b.p);
	output_free(&o);
	return ok;
}

/* No history, no suggestions: only conversions of what is asked. (Not
   incognito_mode: the user dictionary is left out in it.) */
static int
send_config(void)
{
	struct buf c = { 0 }, b = { 0 };
	struct output o = { 0 };
	pb_int(&c, 50, 2);		/* history_learning_level: NO_HISTORY */
	pb_int(&c, 100, 0);		/* use_history_suggest */
	pb_int(&c, 101, 0);		/* use_dictionary_suggest */
	pb_int(&c, 102, 0);		/* use_realtime_conversion */
	pb_int(&b, 1, SET_CONFIG);
	pb_msg(&b, 5, &c);
	int ok = mozc_call(&b, &o);
	free(b.p);
	output_free(&o);
	return ok;
}

/* ---- a session ---- */

static int
session_simple(int type, uint64_t *id)
{
	struct buf b = { 0 };
	struct output o = { 0 };
	pb_int(&b, 1, type);
	if (type != CREATE_SESSION)
		pb_int(&b, 2, *id);
	int ok = mozc_call(&b, &o) && o.error == 0;
	if (type == CREATE_SESSION)
		*id = o.id;
	free(b.p);
	output_free(&o);
	return ok;
}

/* A key: `text` typed as it is, or a special key. */
static int
send_key(uint64_t id, const char *text, int special, int shift, const char *ctx,
    struct output *o)
{
	struct buf k = { 0 }, c = { 0 }, b = { 0 };
	if (text) {
		pb_str(&k, 5, text);
		pb_int(&k, 6, 1);	/* AS_IS */
	} else
		pb_int(&k, 3, special);
	if (shift)
		pb_int(&k, 4, MOD_SHIFT);
	pb_int(&k, 7, 1);		/* mode: HIRAGANA */
	pb_int(&k, 9, 1);		/* activated */
	pb_int(&b, 1, SEND_KEY);
	pb_int(&b, 2, id);
	pb_msg(&b, 3, &k);
	pb_str(&c, 1, ctx);
	pb_int(&c, 3, 1);		/* suppress_suggestion */
	pb_msg(&b, 6, &c);
	int ok = mozc_call(&b, o) && o->error == 0;
	free(b.p);
	return ok;
}

/* The reading, a character at a time, as Mozc has it from a keyboard. In
   one piece it finds a segment's part by the half-width length, and ﾃﾞ is
   two characters where で is one: the half-width candidates of the
   segments after it came out shifted. */
static int
send_reading(uint64_t id, const char *kana, const char *ctx, struct output *o)
{
	while (*kana) {
		char c[8];
		size_t n = 1;
		while (n < sizeof c - 1 && (kana[n] & 0xC0) == 0x80)
			n++;
		memcpy(c, kana, n);
		c[n] = '\0';
		if (!send_key(id, c, 0, 0, ctx, o))
			return 0;
		kana += n;
	}
	return 1;
}

/* The reading converted, in a new session. */
static int
begin(uint64_t *id, const char *ctx, const char *kana, struct output *o)
{
	if (*kana == '\0' || !mozc_ready() || !session_simple(CREATE_SESSION, id))
		return 0;
	if (send_reading(*id, kana, ctx, o)
	    && send_key(*id, NULL, KEY_SPACE, 0, ctx, o) && o->nseg > 0)
		return 1;
	session_simple(DELETE_SESSION, id);
	return 0;
}

/* The focused segment (i) to `want` characters. */
static int
resize(uint64_t id, const char *ctx, int i, int want, struct output *o)
{
	while (i < o->nseg) {
		int have = u8len(o->key[i]);
		if (have == want)
			return 1;
		if (!send_key(id, NULL, have < want ? KEY_RIGHT : KEY_LEFT, 1, ctx, o))
			return 0;
		if (i >= o->nseg || u8len(o->key[i]) == have)
			return i < o->nseg;	/* as far as it goes */
	}
	return 1;
}

static void
do_segment(struct buf *b, const char *ctx, const char *kana, const char *fixed)
{
	struct output o = { 0 };
	uint64_t id;
	struct buf body = { 0 };
	int count = 0, ok;

	if (!begin(&id, ctx, kana, &o)) {
		output_free(&o);
		buf_add(b, "ERR\tno conversion\n");
		return;
	}
	ok = 1;
	for (int i = 0; ok && i < o.nseg; i++) {
		int want = fixed && *fixed ? atoi(fixed) : 0;
		if (fixed && (fixed = strchr(fixed, ',')) != NULL)
			fixed++;
		if (want > 0)
			ok = resize(id, ctx, i, want, &o);
		if (!ok || i >= o.nseg)
			break;
		buf_add(&body, o.key[i]);
		buf_add(&body, "\t");
		buf_add(&body, o.value[i]);
		for (int k = 0; k < o.ncand; k++)
			if (strcmp(o.cand[k], o.value[i]) != 0) {
				buf_add(&body, "\t");
				buf_add(&body, o.cand[k]);
			}
		buf_add(&body, "\n");
		count++;
		if (i + 1 < o.nseg)
			ok = send_key(id, NULL, KEY_RIGHT, 0, ctx, &o);
	}
	session_simple(DELETE_SESSION, &id);
	output_free(&o);
	if (ok) {
		char head[32];
		snprintf(head, sizeof head, "OK\t%d\n", count);
		buf_add(b, head);
		buf_add(b, body.p ? body.p : "");
	} else
		buf_add(b, "ERR\tno conversion\n");
	free(body.p);
}

/* CANDIDATES (whole: one segment) and CONVERT (the best path first). */
static void
do_candidates(struct buf *b, const char *ctx, const char *kana, int convert)
{
	struct output o = { 0 };
	uint64_t id;
	struct buf body = { 0 };
	int count = 0;

	if (!begin(&id, ctx, kana, &o)) {
		output_free(&o);
		buf_add(b, "ERR\tno conversion\n");
		return;
	}
	struct buf best = { 0 };
	buf_add(&best, "");
	for (int i = 0; i < o.nseg; i++)
		buf_add(&best, o.value[i]);
	if (convert) {
		buf_add(&body, best.p);
		buf_add(&body, "\n");
		count++;
	}
	if (resize(id, ctx, 0, u8len(kana), &o) && o.nseg == 1)
		for (int k = 0; k < o.ncand; k++) {
			if (convert && strcmp(o.cand[k], best.p) == 0)
				continue;
			buf_add(&body, o.cand[k]);
			buf_add(&body, "\n");
			count++;
		}
	session_simple(DELETE_SESSION, &id);
	output_free(&o);
	free(best.p);
	char head[32];
	snprintf(head, sizeof head, "OK\t%d\n", count);
	buf_add(b, head);
	buf_add(b, body.p ? body.p : "");
	free(body.p);
}

/* ---- the user dictionary ----
   ~/Library/NBIME/userdict.tsv (reading TAB word TAB kind) as Mozc's
   user_dictionary.db (protocol/user_dictionary_storage.proto), which is
   this program's alone, so it's written anew each time. */

static int
load_userdict(void)
{
	const char *h = getenv("HOME");
	char path[1024], tmp[1100], line[1024];
	struct buf dict = { 0 }, all = { 0 };
	int n = 0;

	snprintf(path, sizeof path, "%s/Library/NBIME/userdict.tsv", h);
	FILE *f = fopen(path, "r");
	pb_int(&dict, 1, 1);
	pb_str(&dict, 3, "NBInputMethod");
	while (f && fgets(line, sizeof line, f) != NULL) {
		line[strcspn(line, "\r\n")] = '\0';
		char *word = strchr(line, '\t');
		if (line[0] == '#' || word == NULL || word == line)
			continue;
		*word++ = '\0';
		char *kind = strchr(word, '\t');
		if (kind)
			*kind++ = '\0';
		if (*word == '\0')
			continue;
		struct buf e = { 0 };
		pb_str(&e, 1, line);
		pb_str(&e, 2, word);
		pb_int(&e, 5, kind && strcmp(kind, "人名") == 0 ? POS_PERSON :
		    kind && strcmp(kind, "地名") == 0 ? POS_PLACE : POS_NOUN);
		pb_msg(&dict, 4, &e);
		n++;
	}
	if (f)
		fclose(f);
	pb_msg(&all, 2, &dict);
	snprintf(path, sizeof path, "%s/user_dictionary.db", profile);
	snprintf(tmp, sizeof tmp, "%s.new", path);
	int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
	int ok = fd >= 0 && write(fd, all.p, all.len) == (ssize_t)all.len;
	if (fd >= 0)
		close(fd);
	free(all.p);
	if (ok)
		rename(tmp, path);
	else
		unlink(tmp);
	return n;
}

static void
reload(void)
{
	struct buf b = { 0 };
	struct output o = { 0 };
	pb_int(&b, 1, RELOAD_AND_WAIT);
	if (mozc_ready())
		mozc_call(&b, &o);
	free(b.p);
	output_free(&o);
}

/* ---- our own socket ---- */

static int
read_line(int fd, char *line, size_t cap)
{
	size_t n = 0;
	for (;;) {
		char c;
		ssize_t r = read(fd, &c, 1);
		if (r <= 0 || n + 1 >= cap)
			return -1;
		if (c == '\n')
			break;
		line[n++] = c;
	}
	line[n] = '\0';
	return (int)n;
}

static int
write_all(int fd, const char *s, size_t n)
{
	while (n > 0) {
		ssize_t w = write(fd, s, n);
		if (w <= 0)
			return -1;
		s += w;
		n -= w;
	}
	return 0;
}

static void
handle(char *line, struct buf *b)
{
	char *f[4] = { "", "", "", "" };
	int n = 0;
	for (char *p = line; p && n < 4; n++) {
		f[n] = p;
		if ((p = strchr(p, '\t')) != NULL)
			*p++ = '\0';
	}
	if (strcmp(f[0], "PING") == 0) {
		buf_add(b, "OK\tmozc\n");
	} else if (strcmp(f[0], "USERDICT") == 0) {
		char head[32];
		snprintf(head, sizeof head, "OK\t%d\n", load_userdict());
		reload();
		buf_add(b, head);
	} else if (n < 3) {
		buf_add(b, "ERR\tbad request\n");
	} else if (strcmp(f[0], "SEGMENT") == 0) {
		do_segment(b, f[1], f[2], f[3]);
	} else if (strcmp(f[0], "CANDIDATES") == 0) {
		do_candidates(b, f[1], f[2], 0);
	} else if (strcmp(f[0], "CONVERT") == 0) {
		do_candidates(b, f[1], f[2], 1);
	} else {
		buf_add(b, "ERR\tunknown command\n");
	}
}

static void *
serve(void *arg)
{
	int fd = (int)(intptr_t)arg, ok = 1;
	char *line = malloc(MAX_LINE);
	while (ok && read_line(fd, line, MAX_LINE) >= 0) {
		struct buf b = { 0 };
		pthread_mutex_lock(&engine_lock);
		handle(line, &b);
		pthread_mutex_unlock(&engine_lock);
		ok = write_all(fd, b.p, b.len) == 0;
		free(b.p);
	}
	free(line);
	close(fd);
	return NULL;
}

/* mozc_server goes when this program does. */
static void
quit(int sig)
{
	if (mozc_pid > 0)
		kill(mozc_pid, SIGTERM);
	_exit(0);
}

int
main(int argc, char **argv)
{
	struct sockaddr_un sa = { .sun_family = AF_UNIX };
	const char *sock = NULL;
	int ch;

	while ((ch = getopt(argc, argv, "m:s:")) != -1)
		switch (ch) {
		case 'm': mozc_path = optarg; break;
		case 's': sock = optarg; break;
		default: mozc_path = NULL; optind = argc; break;
		}
	if (mozc_path == NULL || access(mozc_path, X_OK) != 0 || getenv("HOME") == NULL) {
		fprintf(stderr, "usage: nbime-mozc -m MOZC_SERVER [-s SOCKET]\n");
		return 2;
	}
	snprintf(home, sizeof home, "%s/Library/NBIME", getenv("HOME"));
	mkdir(home, 0755);
	snprintf(profile, sizeof profile, "%s/mozc", home);
	mkdir(profile, 0700);
	if (sock)
		strlcpy(sa.sun_path, sock, sizeof sa.sun_path);
	else {
		snprintf(sa.sun_path, sizeof sa.sun_path, "/tmp/nbime-%u", (unsigned)getuid());
		mkdir(sa.sun_path, 0700);
		strlcat(sa.sun_path, "/mozc.sock", sizeof sa.sun_path);
	}

	signal(SIGPIPE, SIG_IGN);
	signal(SIGTERM, quit);
	signal(SIGINT, quit);
	signal(SIGHUP, quit);
	int ls = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	unlink(sa.sun_path);
	umask(077);
	if (bind(ls, (struct sockaddr *)&sa, sizeof sa) != 0 || listen(ls, 16) != 0) {
		fprintf(stderr, "nbime-mozc: %s: %s\n", sa.sun_path, strerror(errno));
		return 1;
	}
	load_userdict();
	pthread_mutex_lock(&engine_lock);
	if (!mozc_ready())
		fprintf(stderr, "nbime-mozc: %s doesn't answer\n", mozc_path);
	pthread_mutex_unlock(&engine_lock);
	fprintf(stderr, "nbime-mozc: listening on %s\n", sa.sun_path);

	for (;;) {
		int fd = accept4(ls, NULL, NULL, SOCK_CLOEXEC);
		if (fd < 0) {
			if (errno == EINTR || errno == ECONNABORTED)
				continue;
			break;
		}
		pthread_t t;
		if (pthread_create(&t, NULL, serve, (void *)(intptr_t)fd) != 0)
			close(fd);
		else
			pthread_detach(t);
	}
	quit(0);
	return 0;
}
