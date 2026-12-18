/*
 * buf.c - Le texte et les reserves
 *
 * Le texte : un tampon a trou ("gap buffer") qui occupe toute la
 * memoire principale qui reste au demarrage.
 *
 *      tb[0 .. g0)          texte avant le trou
 *      tb[g0 .. g1)         le trou (place libre)
 *      tb[g1 .. b_cap)      texte apres le trou
 *
 * Inserer ou supprimer au curseur ne deplace rien : on deplace le trou
 * jusqu'au curseur, une fois, puis on le remplit ou on l'agrandit.
 *
 * Les reserves (presse-papiers, journaux d'annulation) vivent dans les
 * 4 Ko de RAM caches sous les entrees-sorties, de $D000 a $DFFF. Pour y
 * lire ou y ecrire, on fait disparaitre les E/S le temps de la copie
 * (registre $01) : c'est l'equivalent des pages EMS de la version DOS.
 * Les interruptions sont coupees pendant ce temps : sans E/S, celle du
 * clavier ne pourrait pas lire le CIA. Les cinq reserves
 * se suivent sans trou, dans l'ordre CLIP, JRN, RED, UDEL, UINS : celle
 * qui grandit a chaque frappe (UINS) est la derniere, et l'agrandir ne
 * deplace rien.
 *
 * Un enregistrement de journal :
 *      [ldel:2][lins:2][pos:2][texte supprime][texte insere][total:2]
 * L'en-tete permet d'oublier le plus ancien (en bas de la pile), la
 * longueur totale a la fin de depiler le plus recent.
 */

#include <string.h>
#include <ctype.h>
#include "ed.h"

pos_t b_total = 0;
pos_t b_cap = 0;

static unsigned char *tb;               /* tampon du texte */
static pos_t g0, g1;                    /* le trou */

#define HIB     ((unsigned char *)0xD000)   /* RAM sous les E/S */
#define HCAP    0x1000u                     /* 4 Ko, jusqu'a $DFFF */

static pos_t slen[NST];                 /* longueur de chaque reserve */
static pos_t hused = 0;                 /* total */

/* ------------------------------------------------ RAM sous les E/S */

static unsigned char cpu01;

static void hi_in(void)
{
    __asm__("sei");
    cpu01 = *(unsigned char *)1;
    *(unsigned char *)1 = 0x34;         /* tout en RAM */
}

static void hi_out(void)
{
    *(unsigned char *)1 = cpu01;
    __asm__("cli");
}

/* Debut de la reserve s (decalage depuis HIB) */
static pos_t sbeg(int s)
{
    pos_t b = 0;
    int i;

    for (i = 0; i < s; i++)
        b += slen[i];
    return b;
}

/* Ouvre n octets a la position off de la reserve s ; rend 0 si plein */
static int s_open(int s, pos_t off, pos_t n)
{
    pos_t at = sbeg(s) + off;

    if (n > HCAP - hused) return 0;
    hi_in();
    memmove(HIB + at + n, HIB + at, hused - at);
    hi_out();
    slen[s] += n;
    hused += n;
    return 1;
}

/* Ferme n octets a la position off de la reserve s */
static void s_close(int s, pos_t off, pos_t n)
{
    pos_t at = sbeg(s) + off;

    hi_in();
    memmove(HIB + at, HIB + at + n, hused - at - n);
    hi_out();
    slen[s] -= n;
    hused -= n;
}

static void hput(pos_t at, void *src, pos_t n)
{
    hi_in();
    memcpy(HIB + at, src, n);
    hi_out();
}

static void hget(void *dst, pos_t at, pos_t n)
{
    hi_in();
    memcpy(dst, HIB + at, n);
    hi_out();
}

static void hcopy(pos_t to, pos_t from, pos_t n)
{
    hi_in();
    memmove(HIB + to, HIB + from, n);
    hi_out();
}

static pos_t hword(pos_t at)
{
    pos_t w;

    hget(&w, at, 2);
    return w;
}

/* Copie le texte [a, a + n) en at (dans la RAM du haut) */
static void text_to_hi(pos_t at, pos_t a, pos_t n)
{
    unsigned k;
    unsigned char *p;

    while (n) {
        p = buf_span(a, &k);
        if (k > n) k = n;
        hput(at, p, k);
        at += k;
        a += k;
        n -= k;
    }
}

/* ------------------------------------------------------ le texte */

/*
 * Le tampon prend toute la memoire entre la fin des variables (BSS) et
 * le bas de la pile C : adresses donnees par l'editeur de liens (ed.cfg).
 */
extern char _BSS_RUN__[], _BSS_SIZE__[], _HIMEM__[], _STACKSIZE__[];

int buf_init(void)
{
    tb = (unsigned char *)(_BSS_RUN__ + (unsigned)_BSS_SIZE__);
    b_cap = (unsigned)_HIMEM__ - (unsigned)_STACKSIZE__ - (unsigned)tb;
    buf_reset();
    memset(slen, 0, sizeof(slen));
    hused = 0;
    return 1;
}

void buf_done(void)
{
}

void buf_reset(void)
{
    g0 = 0;
    g1 = b_cap;
    b_total = 0;
}

/* Amene le trou en p */
static void gap_to(pos_t p)
{
    pos_t n;

    if (p < g0) {
        n = g0 - p;
        memmove(tb + g1 - n, tb + p, n);
        g0 -= n;
        g1 -= n;
    } else if (p > g0) {
        n = p - g0;
        memmove(tb + g0, tb + g1, n);
        g0 += n;
        g1 += n;
    }
}

int buf_at(pos_t p)
{
    return p < g0 ? tb[p] : tb[p + (g1 - g0)];
}

unsigned char *buf_span(pos_t p, unsigned *n)
{
    if (p < g0) {
        *n = g0 - p;
        return tb + p;
    }
    *n = b_total - p;
    return tb + p + (g1 - g0);
}

/* Le trou en fin de texte, pour y lire un fichier directement */
unsigned char *buf_gap(unsigned *n)
{
    gap_to(b_total);
    *n = g1 - g0;
    return tb + g0;
}

/* Le trou comme zone de travail temporaire (la liste des fichiers de la
   boite Ouvrir) : valable tant que le texte ne change pas */
unsigned char *buf_scratch(unsigned *n)
{
    *n = g1 - g0;
    return tb + g0;
}

void buf_grow(unsigned n)
{
    g0 += n;
    b_total += n;
}

int buf_ins(pos_t p, char *s, unsigned n)
{
    if (n > g1 - g0) return 0;
    gap_to(p);
    memcpy(tb + g0, s, n);
    g0 += n;
    b_total += n;
    return 1;
}

int buf_insch(pos_t p, int c)
{
    if (g0 == g1) return 0;
    gap_to(p);
    tb[g0++] = (unsigned char)c;
    b_total++;
    return 1;
}

void buf_del(pos_t p, pos_t n)
{
    gap_to(p);
    g1 += n;
    b_total -= n;
}

/* Premier ch a partir de p, ou NOPOS */
pos_t buf_find(pos_t p, int ch)
{
    unsigned n;
    unsigned char *s, *q, c = (unsigned char)ch;

    while (p < b_total) {
        s = buf_span(p, &n);
        q = memchr(s, c, n);
        if (q) return p + (pos_t)(q - s);
        p += n;
    }
    return NOPOS;
}

/* Dernier ch avant p, ou NOPOS. Parcours a reculons, de part et
   d'autre du trou, avec un pointeur : row_start() s'en sert a chaque
   frappe pour trouver le debut du paragraphe. */
pos_t buf_rfind(pos_t p, int ch)
{
    register unsigned char *q;
    unsigned char c = (unsigned char)ch;
    pos_t k;

    if (p > g0) {                       /* partie apres le trou */
        k = p - g0;
        q = tb + g1 + k;
        while (k) {
            if (*--q == c) return g0 + k - 1;
            k--;
        }
        p = g0;
    }
    q = tb + p;                         /* partie avant le trou */
    while (p) {
        if (*--q == c) return p - 1;
        p--;
    }
    return NOPOS;
}

/* Lettre ramenee aux minuscules du PETSCII ($C1-$DA -> $41-$5A) */
static unsigned char fold(unsigned char c)
{
    return (c >= 0xC1 && c <= 0xDA) ? c - 0x80 : c;
}

pos_t buf_search(pos_t from, char *pat, int n, int exact)
{
    pos_t p, L = b_total;
    unsigned char c0 = (unsigned char)pat[0];
    int i;

    if (n == 0 || L < (pos_t)n) return NOPOS;
    if (!exact) c0 = fold(c0);
    for (p = from; p + n <= L; p++) {
        if (exact) {
            if (buf_at(p) != c0) continue;
            for (i = 1; i < n && buf_at(p + i) == (unsigned char)pat[i]; i++)
                ;
        } else {
            if (fold(buf_at(p)) != c0) continue;
            for (i = 1; i < n && fold(buf_at(p + i)) == fold(pat[i]); i++)
                ;
        }
        if (i == n) return p;
    }
    return NOPOS;
}

void buf_mem(unsigned *tused, unsigned *rused, unsigned *rcap)
{
    *tused = b_total;
    *rused = hused;
    *rcap = HCAP;
}

/* ---------------------------------------------------- les reserves */

pos_t st_len(int s)
{
    return slen[s];
}

void st_clear(int s)
{
    if (slen[s]) s_close(s, 0, slen[s]);
}

/* La reserve s recoit une copie du texte [a, b) */
int st_set(int s, pos_t a, pos_t b)
{
    st_clear(s);
    if (!s_open(s, 0, b - a)) return 0;
    text_to_hi(sbeg(s), a, b - a);
    return 1;
}

int buf_setclip(pos_t a, pos_t b)
{
    return st_set(ST_CLIP, a, b);
}

pos_t buf_cliplen(void)
{
    return slen[ST_CLIP];
}

/* La reserve d recoit les n premiers octets de src (src avant d) */
int st_copy(int d, int src, pos_t n)
{
    st_clear(d);
    if (!s_open(d, 0, n)) return 0;
    hcopy(sbeg(d), sbeg(src), n);
    return 1;
}

int st_putc(int s, int c)
{
    unsigned char b = (unsigned char)c;

    if (!s_open(s, slen[s], 1)) return 0;
    hput(sbeg(s) + slen[s] - 1, &b, 1);
    return 1;
}

void st_unputc(int s)
{
    if (slen[s]) s_close(s, slen[s] - 1, 1);
}

int st_pushc(int s, int c)
{
    unsigned char b = (unsigned char)c;

    if (!s_open(s, 0, 1)) return 0;
    hput(sbeg(s), &b, 1);
    return 1;
}

/* Insere la reserve s dans le texte en p ; rend le nombre d'octets
   inseres (moins que la reserve si le texte est plein) */
pos_t st_insert(int s, pos_t p)
{
    pos_t n = slen[s];

    if (n > g1 - g0) n = g1 - g0;
    if (n == 0) return 0;
    gap_to(p);
    hget(tb + g0, sbeg(s), n);
    g0 += n;
    b_total += n;
    return n;
}

/* ------------------------------------------------------- journaux */

pos_t jn_len(int j)
{
    return slen[j];
}

int jn_push(int j, pos_t p)
{
    pos_t ld = slen[ST_UDEL], li = slen[ST_UINS], tot = 8 + ld + li, at, w[3];

    if (!s_open(j, slen[j], tot)) return 0;
    at = sbeg(j) + slen[j] - tot;
    w[0] = ld;
    w[1] = li;
    w[2] = p;
    hput(at, w, 6);
    hcopy(at + 6, sbeg(ST_UDEL), ld + li);     /* UDEL et UINS se suivent */
    hput(at + 6 + ld + li, &tot, 2);
    st_clear(ST_UINS);
    st_clear(ST_UDEL);
    return 1;
}

int jn_pop(int j, pos_t *p)
{
    pos_t end, tot, at, ld, li;

    if (slen[j] == 0) return 0;
    st_clear(ST_UINS);
    st_clear(ST_UDEL);
    end = sbeg(j) + slen[j];
    tot = hword(end - 2);
    at = end - tot;
    ld = hword(at);
    li = hword(at + 2);
    if (!s_open(ST_UDEL, 0, ld + li)) return 0;
    hcopy(sbeg(ST_UDEL), at + 6, ld + li);      /* le journal est avant */
    slen[ST_UDEL] = ld;                          /* coupe en deux */
    slen[ST_UINS] = li;
    *p = hword(at + 4);
    s_close(j, slen[j] - tot, tot);
    return 1;
}

int jn_drop_oldest(int j)
{
    pos_t at, tot;

    if (slen[j] == 0) return 0;
    at = sbeg(j);
    tot = 8 + hword(at) + hword(at + 2);
    s_close(j, 0, tot);
    return 1;
}
