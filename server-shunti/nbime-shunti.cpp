/*
 * nbime-shunti: shuntelligence, shunti IME's conversion engine, for
 * NBInputMethod. Protocol: see ../PROTOCOL.md
 *
 * usage: nbime-shunti -d DIR [-s SOCKET]
 *
 * DIR has the dictionary (kkc_lex_clean.bin), its table of spellings
 * (kkc_variants_clean.tsv) and the model (S9.bin); see get-shunti.sh. The engine is C++ with no libraries, and is linked in. It
 * converts a whole reading into words; the words are put together here
 * into bunsetsu. What the user chooses is learned by NBInputMethod, for
 * every engine alike, so the engine's own learning isn't used.
 */
#include <sys/types.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <algorithm>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <fstream>
#include <mutex>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

#include "engine/engine.h"
#include "pos_classes.h"

using u16 = std::u16string;
using std::string;

static const size_t MAX_LINE = 8192;
static const int MAX_CANDS = 30;
static const int USER_BONUS = 800;	/* shunti IME's own: a registered
					   word before the dictionary's */
static kkc_engine *engine;
static std::mutex engine_lock;

/* ---- text ---- */

static const uint16_t *p16(const u16 &s) { return reinterpret_cast<const uint16_t *>(s.data()); }

static u16
to16(const string &s)
{
	u16 o;
	for (size_t i = 0; i < s.size(); ) {
		unsigned char c = s[i];
		int n = c < 0x80 ? 1 : c >> 5 == 6 ? 2 : c >> 4 == 14 ? 3 : c >> 3 == 30 ? 4 : 0;
		if (n == 0 || i + n > s.size()) {	/* not UTF-8 */
			i++;
			continue;
		}
		unsigned cp = n == 1 ? c : c & (0x7f >> n);
		for (int k = 1; k < n; k++)
			cp = cp << 6 | (s[i + k] & 0x3f);
		i += n;
		if (cp >= 0x10000) {
			cp -= 0x10000;
			o += char16_t(0xD800 + (cp >> 10));
			o += char16_t(0xDC00 + (cp & 0x3ff));
		} else
			o += char16_t(cp);
	}
	return o;
}

static string
to8(const u16 &s)
{
	string o;
	for (size_t i = 0; i < s.size(); i++) {
		unsigned cp = s[i];
		if (cp >= 0xD800 && cp < 0xDC00 && i + 1 < s.size())
			cp = 0x10000 + ((cp - 0xD800) << 10) + (s[++i] - 0xDC00);
		if (cp == '\t' || cp == '\n' || cp == '\r')	/* the protocol's */
			cp = ' ';
		if (cp < 0x80)
			o += char(cp);
		else if (cp < 0x800) {
			o += char(0xC0 | cp >> 6);
			o += char(0x80 | (cp & 0x3f));
		} else if (cp < 0x10000) {
			o += char(0xE0 | cp >> 12);
			o += char(0x80 | (cp >> 6 & 0x3f));
			o += char(0x80 | (cp & 0x3f));
		} else {
			o += char(0xF0 | cp >> 18);
			o += char(0x80 | (cp >> 12 & 0x3f));
			o += char(0x80 | (cp >> 6 & 0x3f));
			o += char(0x80 | (cp & 0x3f));
		}
	}
	return o;
}

static u16
katakana(u16 s)
{
	for (char16_t &c : s)
		if (c >= u'ぁ' && c <= u'ゖ')
			c += 0x60;
	return s;
}

/* ---- conversion ---- */

struct Part { u16 reading, text; };

/* How many characters of `kana` make one conversion: the model has a
   limit, shared with the context. */
static const size_t CHUNK = 60;

/* Candidates for the whole of `kana`, best first; none when it can't. */
static std::vector<u16>
convert(const u16 &ctx, const u16 &kana, int max)
{
	std::vector<uint16_t> out(1 << 16);
	std::vector<u16> r;
	int n = kkc_convert(engine, p16(ctx), int(ctx.size()), p16(kana), int(kana.size()),
	    max, 1, out.data(), int(out.size()));
	const char16_t *p = reinterpret_cast<const char16_t *>(out.data());
	for (int i = 0; i < n; i++) {
		r.emplace_back(p);
		p += r.back().size() + 1;
	}
	return r;
}

/* The words of the conversion just made, put together into bunsetsu: a
   content word and the particles and endings after it. The rule is
   shunti IME's (group_phrases in its desktop/core/converter.cpp, MIT). */
static char
pos_class(int id)
{
	return id >= 0 && id < shunti::POS_CLASS_COUNT ? shunti::POS_CLASSES[id] : '0';
}

static bool
is_punct(const u16 &s)
{
	return !s.empty() && s.find_first_not_of(u"、。，．！？!?…‥・,.") == u16::npos;
}

/* One character left in kana is no segment of its own: a particle after a
   registered word, an ending (出かけ + る). */
static bool
is_loose_kana(const u16 &reading, const u16 &text)
{
	return reading == text && text.size() == 1 && text[0] >= u'ぁ' && text[0] <= u'ん';
}

static std::vector<Part>
bunsetsu(const u16 &kana, const u16 &best)
{
	int32_t end[512], len[512], lid[512], rid[512];
	int n = kkc_last_segments(engine, end, len, 512);
	std::vector<Part> parts;
	int r = 0, s = 0;
	bool tail = false;		/* past the content word */

	if (n <= 0 || kkc_last_segment_pos(engine, lid, rid, 512) != n)
		return { { kana, best } };
	for (int i = 0; i < n; i++) {
		if (end[i] <= r || end[i] > int(kana.size()) || len[i] < 0
		    || s + len[i] > int(best.size()))
			return { { kana, best } };
		u16 reading = kana.substr(r, end[i] - r), text = best.substr(s, len[i]);
		r = end[i];
		s += len[i];
		bool attach = i > 0 && (pos_class(lid[i]) == '1' || is_punct(text)
		    || is_loose_kana(reading, text)
		    || (pos_class(lid[i]) == '4' && pos_class(rid[i - 1]) == '3'));
		bool head = i > 0 && !attach && pos_class(rid[i - 1]) == '2' && !tail;
		if (attach || head) {
			parts.back().reading += reading;
			parts.back().text += text;
			if (!head)
				tail = true;
		} else {
			parts.push_back({ reading, text });
			tail = false;
		}
	}
	/* The words aren't those of `best` (a number written another way). */
	if (r != int(kana.size()) || s != int(best.size()))
		return { { kana, best } };
	return parts;
}

static bool
segment(u16 ctx, u16 kana, const char *fixed, std::vector<Part> &parts)
{
	/* The lengths asked for, each a segment by itself. */
	while (*fixed && !kana.empty()) {
		int want = atoi(fixed);
		if (want <= 0)
			break;
		u16 r = kana.substr(0, want);
		std::vector<u16> c = convert(ctx, r, 1);
		if (c.empty())
			return false;
		parts.push_back({ r, c[0] });
		ctx += c[0];
		kana.erase(0, r.size());
		if ((fixed = strchr(fixed, ',')) == nullptr)
			break;
		fixed++;
	}
	while (!kana.empty()) {
		u16 r = kana.substr(0, CHUNK);
		std::vector<u16> c = convert(ctx, r, 1);
		if (c.empty())
			return false;
		std::vector<Part> p = bunsetsu(r, c[0]);
		/* More to come: the end of this piece, where a word may be cut
		   short, is done again with it. */
		if (r.size() < kana.size())
			for (size_t cut = 0; cut < 12 && p.size() > 1; p.pop_back())
				cut += p.back().reading.size();
		for (Part &x : p) {
			ctx += x.text;
			kana.erase(0, x.reading.size());
			parts.push_back(std::move(x));
		}
	}
	return !parts.empty();
}

/* ---- the user dictionary (~/Library/NBIME/userdict.tsv) ---- */

static bool
add_word(const u16 &r, const u16 &w, const u16 &like_r, const u16 &like_w)
{
	/* The part of speech and the cost are those of a word like it. */
	return kkc_user_add_like2(engine, p16(r), int(r.size()), p16(w), int(w.size()),
	    p16(like_r), int(like_r.size()), p16(like_w), int(like_w.size()), USER_BONUS, 0) > 0;
}

static int
load_userdict(void)
{
	std::ifstream f(string(getenv("HOME")) + "/Library/NBIME/userdict.tsv");
	string line;
	int n = 0;

	kkc_user_clear(engine);
	while (std::getline(f, line)) {
		if (!line.empty() && line.back() == '\r')
			line.pop_back();
		size_t t = line.find('\t');
		if (t == string::npos || t == 0 || line[0] == '#')
			continue;
		size_t t2 = line.find('\t', t + 1);
		string kind = t2 == string::npos ? "" : line.substr(t2 + 1);
		u16 r = to16(line.substr(0, t));
		u16 w = to16(line.substr(t + 1, t2 == string::npos ? t2 : t2 - t - 1));
		if (r.empty() || w.empty())
			continue;
		if ((kind == "人名" && add_word(r, w, u"たなか", u"田中"))
		    || (kind == "地名" && add_word(r, w, u"とうきょう", u"東京"))
		    || add_word(r, w, u"ねこ", u"猫"))
			n++;
	}
	return n;
}

/* ---- the socket ---- */

static string
ok_lines(const std::vector<string> &lines)
{
	string b = "OK\t" + std::to_string(lines.size()) + "\n";
	for (const string &l : lines)
		b += l + "\n";
	return b;
}

static string
handle(char *line)
{
	const char *f[4] = { "", "", "", "" };
	int n = 0;
	for (char *p = line; p && n < 4; n++) {
		f[n] = p;
		if ((p = strchr(p, '\t')) != nullptr)
			*p++ = '\0';
	}
	string cmd = f[0];
	if (cmd == "PING")
		return "OK\tshunti\n";
	if (cmd == "USERDICT")
		return "OK\t" + std::to_string(load_userdict()) + "\n";
	if (n < 3)
		return "ERR\tbad request\n";
	u16 ctx = to16(f[1]), kana = to16(f[2]);
	std::vector<string> lines;
	if (cmd == "SEGMENT") {
		std::vector<Part> parts;
		if (!kana.empty() && segment(ctx, kana, f[3], parts))
			for (const Part &p : parts)
				lines.push_back(to8(p.reading) + "\t" + to8(p.text));
	} else if (cmd == "CANDIDATES" || cmd == "CONVERT") {
		std::vector<u16> c;
		if (!kana.empty())
			c = convert(ctx, kana, MAX_CANDS);
		/* As it is typed, and in katakana, are always there. */
		if (!c.empty())
			for (const u16 &x : { kana, katakana(kana) })
				if (std::find(c.begin(), c.end(), x) == c.end())
					c.push_back(x);
		for (const u16 &x : c)
			lines.push_back(to8(x));
	} else
		return "ERR\tunknown command\n";
	return lines.empty() ? "ERR\tno conversion\n" : ok_lines(lines);
}

static bool
read_line(int fd, string &line)
{
	char c;
	line.clear();
	while (read(fd, &c, 1) == 1) {
		if (c == '\n')
			return true;
		if (line.size() + 1 >= MAX_LINE)
			return false;
		line += c;
	}
	return false;
}

static void
serve(int fd)
{
	string line;
	bool ok = true;
	while (ok && read_line(fd, line)) {
		string b;
		{
			std::lock_guard<std::mutex> hold(engine_lock);
			b = handle(line.data());
		}
		for (size_t off = 0; ok && off < b.size(); ) {
			ssize_t w = write(fd, b.data() + off, b.size() - off);
			ok = w > 0;
			off += ok ? w : 0;
		}
	}
	close(fd);
}

/* Mapped, not read in: the pages are shared and can be given back. */
static const void *
map_file(const string &path, size_t &size)
{
	struct stat st;
	int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
	void *p = MAP_FAILED;
	if (fd >= 0 && fstat(fd, &st) == 0 && st.st_size > 0) {
		size = st.st_size;
		p = mmap(nullptr, size, PROT_READ, MAP_SHARED, fd, 0);
	}
	if (p == MAP_FAILED)
		fprintf(stderr, "nbime-shunti: %s: %s\n", path.c_str(), strerror(errno));
	if (fd >= 0)
		close(fd);
	return p == MAP_FAILED ? nullptr : p;
}

int
main(int argc, char **argv)
{
	struct sockaddr_un sa = {};
	string dir, sock;
	int ch;

	while ((ch = getopt(argc, argv, "d:s:")) != -1)
		switch (ch) {
		case 'd': dir = optarg; break;
		case 's': sock = optarg; break;
		default: dir.clear(); optind = argc; break;
		}
	if (dir.empty() || getenv("HOME") == nullptr) {
		fprintf(stderr, "usage: nbime-shunti -d DIR [-s SOCKET]\n");
		return 2;
	}
	size_t lex_size = 0, model_size = 0;
	const void *lex = map_file(dir + "/kkc_lex_clean.bin", lex_size);
	const void *model = map_file(dir + "/S9.bin", model_size);
	if (lex == nullptr || model == nullptr)
		return 1;
	engine = kkc_open(lex, lex_size, model, model_size);
	if (engine == nullptr) {
		fprintf(stderr, "nbime-shunti: the dictionary or the model in %s is no good\n", dir.c_str());
		return 1;
	}
	std::ifstream f(dir + "/kkc_variants_clean.tsv");
	u16 variants = to16(string(std::istreambuf_iterator<char>(f), {}));
	if (kkc_set_variants(engine, p16(variants), int(variants.size())) <= 0)
		fprintf(stderr, "nbime-shunti: no kkc_variants_clean.tsv in %s\n", dir.c_str());
	kkc_set_threads(engine, 2);
	kkc_set_latin_mid2(engine, 1);	/* as S9 was trained */
	kkc_set_typo(engine, 0, 0);	/* the reading is what was typed */
	load_userdict();

	if (sock.empty()) {
		sock = "/tmp/nbime-" + std::to_string(getuid());
		mkdir(sock.c_str(), 0700);
		sock += "/shunti.sock";
	}
	sa.sun_family = AF_UNIX;
	if (sock.size() >= sizeof sa.sun_path) {
		fprintf(stderr, "nbime-shunti: %s: too long\n", sock.c_str());
		return 1;
	}
	strcpy(sa.sun_path, sock.c_str());
	signal(SIGPIPE, SIG_IGN);
	int ls = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	unlink(sa.sun_path);
	umask(077);
	if (bind(ls, (struct sockaddr *)&sa, sizeof sa) != 0 || listen(ls, 16) != 0) {
		fprintf(stderr, "nbime-shunti: %s: %s\n", sa.sun_path, strerror(errno));
		return 1;
	}
	fprintf(stderr, "nbime-shunti: listening on %s\n", sa.sun_path);
	for (;;) {
		int fd = accept4(ls, nullptr, nullptr, SOCK_CLOEXEC);
		if (fd >= 0)
			std::thread(serve, fd).detach();
		else if (errno != EINTR && errno != ECONNABORTED)
			return 1;
	}
}
