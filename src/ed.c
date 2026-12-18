/*
 * ed.c - ED : editeur de texte pour Commodore 64, facon EDIT,
 *        avec retour automatique a la ligne
 *
 * Portage de la version 5.0.2 pour MS-DOS. Meme moteur, memes menus,
 * memes boites ; l'ecran passe a 40 colonnes, le clavier est celui du
 * C64 (voir kbd.c et la boite Clavier, F1), les fichiers sont des SEQ
 * en PETSCII sur disquette.
 *
 * Compilation (cc65) : voir le Makefile.
 *
 * Boucle principale : on lit une touche, on l'execute, et on ne
 * redessine que s'il ne reste plus de touche en attente. Les
 * repetitions rapides ne s'accumulent donc jamais en retard.
 */

#include <cbm.h>
#include <string.h>
#include "ed.h"

static pos_t cur = 0;           /* position du curseur */
static pos_t anchor = NOPOS;    /* autre bout de la selection */
static pos_t top = 0;           /* debut de la rangee en haut d'ecran */
static int goal = -1;           /* colonne visee par Haut/Bas */
static int insmode = 1, dirty = 0, neednorm = 0, quit = 0;

#define T_MSG    180            /* 3 s : duree d'un message d'information */
static int trows;               /* rangees de texte */
static int crow = 0, ccol = 0;  /* curseur a l'ecran */
static char fname[NAMELEN];     /* "8:nom", vide : sans nom */
static char *msg = 0;           /* message de la ligne du bas, ou 0 */
static int msg_warn = 0;        /* avertissement (rouge) et non information */
static unsigned msg_t = 0;      /* top d'horloge de son affichage */
static char findstr[32];        /* texte cherche */
static char repstr[32];         /* texte de remplacement */
static int f_case = 0, f_word = 0;  /* differencier la casse, mot entier */
static int bar_hot = 0;         /* C= enfonce : lettres d'acces allumees */
static pos_t rs[TROWS + 2];
static char t[200];             /* texte des boites et des messages composes */

/*
 * Message dans la ligne du bas. Information : 3 s ou jusqu'a la touche
 * suivante. Avertissement (rouge) : jusqu'a la touche suivante.
 * Les erreurs a acquitter passent par err_box().
 */
static unsigned msg_gen = 0;    /* change a chaque message */

static void say(char *s, int warn)
{
    msg_gen++;
    msg = s;
    msg_warn = warn;
    msg_t = kbd_ticks();
}

/* ---------------------------------------------------------------- etat */

static int has_sel(void)  { return anchor != NOPOS && anchor != cur; }
static pos_t sel_a(void)  { return anchor < cur ? anchor : cur; }
static pos_t sel_b(void)  { return anchor < cur ? cur : anchor; }

static void set_cur(pos_t p)
{
    if (p > BLEN()) p = BLEN();
    cur = p;
}

static void move_to(pos_t p, int shift)
{
    if (shift) {
        if (anchor == NOPOS) anchor = cur;
    } else
        anchor = NOPOS;
    set_cur(p);
}

static void u_reset(void);
static void touched(pos_t p);
static pos_t shown_top;

static void new_doc(void)
{
    shown_top = NOPOS;                  /* l'ecran est a refaire */
    cur = top = 0;
    anchor = NOPOS;
    dirty = 0;
    goal = -1;
    neednorm = 0;
    u_reset();
}

/* ---------------------------------------------------------- edition */

static void del_range(pos_t a, pos_t b)
{
    anchor = NOPOS;               /* une ancre perimee pointerait n'importe ou */
    if (b <= a) return;
    set_cur(a);
    buf_del(a, b - a);
    if (a < top) top = (top >= b) ? top - (b - a) : a;
    if (a <= top) neednorm = 1;         /* voir need_norm() */
    touched(a);
    dirty = 1;
}

/*
 * n octets vont etre inseres au curseur. Le haut de la page (top) est un
 * debut de rangee ; il ne peut changer que si la modification est avant
 * lui, ou juste dessus (la coupure de la rangee precedente depend du
 * premier caractere de la suivante). Sinon, inutile de le recalculer :
 * c'est un parcours du paragraphe a chaque frappe d'economise.
 */
static void need_norm(pos_t n)
{
    if (cur < top) top += n;
    if (cur <= top) neednorm = 1;
    touched(cur);
}

static void del_sel(void)
{
    if (has_sel()) del_range(sel_a(), sel_b());
    anchor = NOPOS;
}

/* Insere une reserve au curseur ; rend le nombre d'octets inseres */
static pos_t ins_store(int s)
{
    pos_t n = st_len(s), done;

    if (n == 0) return 0;
    done = st_insert(s, cur);
    if (done == 0) {
        say("Memoire pleine", 1);
        return 0;
    }
    if (done < n) say("Memoire pleine : collage partiel", 1);
    need_norm(done);
    cur += done;
    dirty = 1;
    return done;
}

/* ------------------------------------------------------ annulation */

/*
 * Annulation a plusieurs niveaux, limitee seulement par la memoire des
 * reserves (4 Ko sous les E/S, voir buf.c).
 *
 * La modification courante (position u_p, texte supprime ST_UDEL, texte
 * insere ST_UINS) reste "ouverte" tant que la frappe peut l'allonger.
 * Les precedentes sont rangees dans le journal ST_JRN (pile) ; celles
 * qu'on a annulees sont dans ST_RED. Chronologiquement :
 *
 *      ST_JRN (de la plus ancienne a la plus recente), courante,
 *      puis ST_RED (de la plus recente a la plus ancienne)
 *
 * Annuler remplace, en u_p, le texte insere par le texte supprime ;
 * Refaire fait l'inverse. Une nouvelle modification vide ST_RED.
 *
 * Les frappes successives forment une seule modification : une suite
 * de caracteres tapes (DEL compris, pour corriger une faute), une suite
 * de DEL, une suite de INST. Toute autre commande termine le groupe.
 *
 * Quand les reserves sont pleines, on oublie d'abord ST_RED, puis les
 * plus anciennes modifications : jamais la courante. Si une modification
 * ne peut pas etre memorisee, tout l'historique est abandonne : il ne
 * correspondrait plus au texte.
 */
#define R_NONE  0
#define R_TYPE  1                       /* frappe */
#define R_BKSP  2                       /* DEL */
#define R_DEL   3                       /* INST */

static int u_have = 0;          /* une modification courante existe */
static int u_undone = 0;        /* ...et elle est annulee : Refaire possible */
static int u_lost = 0;          /* la derniere n'a pas pu etre memorisee */
static int u_run = R_NONE;      /* groupe qui peut encore s'allonger */
static int u_keep = 0;          /* la commande en cours l'a allonge */
static pos_t u_p = 0;

/* Oublie la modification courante seulement */
static void u_forget(void)
{
    st_clear(ST_UDEL);
    st_clear(ST_UINS);
    u_have = u_undone = 0;
    u_run = R_NONE;
}

/* Oublie tout l'historique */
static void u_reset(void)
{
    u_forget();
    st_clear(ST_JRN);
    st_clear(ST_RED);
    u_lost = 0;
}

/* Une modification n'a pas pu etre memorisee */
static void u_fail(void)
{
    u_reset();
    u_lost = 1;
}

/* Libere de la place dans les reserves : "refaire" d'abord, puis les
   plus anciennes modifications (jamais la courante). Rend 1 si quelque
   chose a ete libere. */
static int hist_yield(void)
{
    if (jn_len(ST_RED)) {
        st_clear(ST_RED);
        return 1;
    }
    if (jn_len(ST_JRN)) {
        jn_drop_oldest(ST_JRN);
        return 1;
    }
    return 0;
}

/* Ajoute un octet a une reserve de la modification courante */
static int u_putc(int s, int c)
{
    while (!st_putc(s, c))
        if (!hist_yield()) return 0;
    return 1;
}

/* Le groupe en cours peut-il s'allonger en genre "run" ? */
static int u_cont(int run)
{
    return u_have && !u_undone && u_run == run;
}

/* La modification courante rejoint le journal. Rend 0 si elle n'a pas
   pu y etre rangee : l'historique est alors abandonne. */
static int u_commit(void)
{
    if (!u_have) return 1;
    if (u_undone || (st_len(ST_UDEL) == 0 && st_len(ST_UINS) == 0)) {
        u_forget();                     /* annulee (rien a refaire) ou vide */
        return 1;
    }
    while (!jn_push(ST_JRN, u_p))
        if (!jn_drop_oldest(ST_JRN)) {
            u_reset();
            return 0;
        }
    u_forget();
    return 1;
}

/* Nouvelle modification en a : [a, b) va etre supprime */
static void u_begin(pos_t a, pos_t b, int run)
{
    st_clear(ST_RED);                   /* plus de "refaire" */
    u_commit();
    u_lost = 0;
    u_p = a;
    while (!st_set(ST_UDEL, a, b))
        if (!hist_yield()) {
            u_fail();
            return;
        }
    u_have = 1;
    u_run = run;
    u_keep = 1;
}

/* Suppression de [a, b) d'un seul coup (selection, mot, couper) */
static void del_rec(pos_t a, pos_t b)
{
    if (b > a) u_begin(a, b, R_NONE);
    del_range(a, b);
}

static void del_sel_rec(void)
{
    if (has_sel()) del_rec(sel_a(), sel_b());
    anchor = NOPOS;
}

/* DEL d'un caractere (sans selection) */
static void bksp_char(void)
{
    int c = buf_at(cur - 1);
    pos_t li = st_len(ST_UINS);

    if (u_cont(R_TYPE) && li > 0 && cur == u_p + li) {
        st_unputc(ST_UINS);             /* faute corrigee pendant la frappe */
        u_keep = 1;
    } else if ((u_cont(R_TYPE) || u_cont(R_BKSP)) && li == 0 &&
               cur == u_p && st_pushc(ST_UDEL, c)) {
        u_p--;                          /* le groupe recule */
        u_keep = 1;
    } else
        u_begin(cur - 1, cur, R_BKSP);
    del_range(cur - 1, cur);
}

/* INST d'un caractere (sans selection) : efface a droite */
static void del_char(void)
{
    if (u_cont(R_DEL) && st_len(ST_UINS) == 0 && cur == u_p) {
        if (u_putc(ST_UDEL, buf_at(cur)))
            u_keep = 1;
        else
            u_fail();
    } else
        u_begin(cur, cur + 1, R_DEL);
    del_range(cur, cur + 1);
}

/* La courante ne convient pas : va chercher dans les journaux la
   modification a annuler (redo = 0) ou a refaire (redo = 1).
   Rend 0 s'il n'y en a pas. */
static int u_fetch(int redo)
{
    pos_t p;

    if (!redo) {
        if (jn_len(ST_JRN) == 0) return 0;
        if (u_have) {                   /* la courante, annulee, passe dans "refaire" */
            while (!jn_push(ST_RED, u_p))
                if (!jn_drop_oldest(ST_JRN)) return 0;
            u_forget();
        }
        while (!jn_pop(ST_JRN, &p))
            if (jn_len(ST_JRN) == 0 || !hist_yield()) return 0;
        u_have = 1;
        u_undone = 0;
    } else {
        if (jn_len(ST_RED) == 0) return 0;
        if (u_have && !u_commit()) return 0;
        while (!jn_pop(ST_RED, &p))
            if (jn_len(ST_RED) == 0 || !hist_yield()) return 0;
        u_have = 1;
        u_undone = 1;
    }
    u_p = p;
    u_run = R_NONE;
    return 1;
}

/* Annuler (redo = 0) ou refaire (redo = 1) */
static void do_undo(int redo)
{
    pos_t rem, want, done;

    if (!u_have || u_undone != redo) {
        if (!u_fetch(redo)) {
            if (u_lost)
                say("Annulation impossible : memoire", 1);
            else
                say(redo ? "Rien a refaire" : "Rien a annuler", 0);
            return;
        }
    }
    rem = st_len(redo ? ST_UDEL : ST_UINS);
    want = st_len(redo ? ST_UINS : ST_UDEL);
    if (u_p + rem > BLEN()) {           /* ne devrait jamais arriver */
        u_reset();
        say("Annulation impossible", 1);
        return;
    }
    anchor = NOPOS;
    set_cur(u_p);
    del_range(u_p, u_p + rem);
    done = ins_store(redo ? ST_UINS : ST_UDEL);
    if (done < want) {                  /* memoire pleine : a moitie fait */
        u_reset();
        return;
    }
    if (!redo && want) anchor = u_p;    /* texte retabli selectionne */
    u_undone = !redo;
    u_run = R_NONE;
    say(redo ? "Modification refaite" : "Modification annulee", 0);
}

static void type_char(int c)
{
    if (has_sel()) {
        u_begin(sel_a(), sel_b(), R_TYPE);
        del_sel();
    } else if (u_cont(R_TYPE) && cur == u_p + st_len(ST_UINS))
        u_keep = 1;                     /* la frappe continue */
    else
        u_begin(cur, cur, R_TYPE);
    if (!insmode && c != NL && cur < BLEN() && buf_at(cur) != NL) {
        if (u_have && !u_putc(ST_UDEL, buf_at(cur))) u_fail();
        del_range(cur, cur + 1);
    }
    if (!buf_insch(cur, c)) {
        say("Memoire pleine", 1);
        return;
    }
    if (u_have && !u_putc(ST_UINS, c)) u_fail();
    need_norm(1);
    cur++;
    dirty = 1;
}

/* --------------------------------------------------------- mouvements */

static void line_up(int shift)
{
    pos_t r = row_start(cur);

    if (goal < 0) goal = col_of(r, cur);
    if (r == 0) {
        if (shift) move_to(0, shift);
        return;
    }
    move_to(pos_at_col(row_start(r - 1), goal), shift);
}

static void line_down(int shift)
{
    pos_t r = row_start(cur), e;

    if (goal < 0) goal = col_of(r, cur);
    e = lay_row(r, -1);
    if (e > BLEN()) {
        if (shift) move_to(BLEN(), shift);
        return;
    }
    move_to(pos_at_col(e, goal), shift);
}

static void page_down(int shift)
{
    pos_t r = row_start(cur), e, L = BLEN();
    int i;

    if (goal < 0) goal = col_of(r, cur);
    for (i = 0; i < trows - 1; i++) {
        e = lay_row(r, -1);
        if (e > L) break;
        r = e;
        e = lay_row(top, -1);
        if (e <= L) top = e;
    }
    move_to(pos_at_col(r, goal), shift);
}

static void page_up(int shift)
{
    pos_t r = row_start(cur);
    int i;

    if (goal < 0) goal = col_of(r, cur);
    for (i = 0; i < trows - 1 && r > 0; i++) {
        r = row_start(r - 1);
        if (top > 0) top = row_start(top - 1);
    }
    move_to(pos_at_col(r, goal), shift);
}

static pos_t row_end(pos_t p)
{
    pos_t e = lay_row(row_start(p), -1);
    return e > BLEN() ? BLEN() : e - 1;
}

/* Lettre (minuscule ou majuscule du PETSCII) ou chiffre */
static int isword(int c)
{
    return (c >= 0x41 && c <= 0x5A) || (c >= 0xC1 && c <= 0xDA) ||
           (c >= '0' && c <= '9');
}

/* Debut du mot precedent / du mot suivant (convention DOS et Word) */
static pos_t word_left(pos_t p)
{
    while (p > 0 && !isword(buf_at(p - 1))) p--;
    while (p > 0 && isword(buf_at(p - 1))) p--;
    return p;
}

static pos_t word_right(pos_t p)
{
    pos_t L = BLEN();

    while (p < L && isword(buf_at(p))) p++;
    while (p < L && !isword(buf_at(p))) p++;
    return p;
}

static pos_t para_up(pos_t p)
{
    pos_t q;

    if (p > 0 && buf_at(p - 1) == NL) p--;
    q = buf_rfind(p, NL);
    return q == NOPOS ? 0 : q + 1;
}

static pos_t para_down(pos_t p)
{
    pos_t q = buf_find(p, NL);
    return q == NOPOS ? BLEN() : q + 1;
}

/* ------------------------------------------------------------ ecran */

/*
 * Barre d'etat (derniere rangee) : a gauche, le message en cours ou
 * l'aide permanente ; a droite, le mode de frappe (INS ou RFP).
 */
#define SDIV    (SCOLS - 6)             /* colonne du separateur */

static void draw_status(int all)
{
    static unsigned gen;
    static int none, ins;
    int a = (msg && msg_warn) ? A_WARN : A_STAT;

    if (!all && gen == msg_gen && none == !msg && ins == insmode)
        return;                         /* rien n'a change */
    gen = msg_gen;
    none = !msg;
    ins = insmode;
    scr_fill(SROW, 0, SDIV, ' ', a);
    scr_puts(SROW, 1, msg ? msg : "F1=Aide   C= ou F8=Menus", a);
    scr_fill(SROW, SDIV, SCOLS - SDIV, ' ', A_STAT2);
    scr_fill(SROW, SDIV, 1, G_V, A_STAT2);
    scr_puts(SROW, SDIV + 2, insmode ? "INS" : "RFP", A_STAT2);
}

/* Cadre du texte : rangees TROW0 - 1 et TROW0 + TROWS */
static void draw_frame(void)
{
    int r, rb = TROW0 + TROWS;

    scr_fill(TROW0 - 1, 0, SCOLS, G_H, A_FRAME);
    scr_fill(TROW0 - 1, 0, 1, G_TL, A_FRAME);
    scr_fill(TROW0 - 1, SCOLS - 1, 1, G_TR, A_FRAME);
    for (r = TROW0; r < rb; r++)
        scr_fill(r, 0, 1, G_V, A_FRAME);
    scr_fill(rb, 0, SCOLS, G_H, A_FRAME);
    scr_fill(rb, 0, 1, G_BL, A_FRAME);
    scr_fill(rb, SCOLS - 1, 1, G_BR, A_FRAME);
}

/*
 * Barre de defilement verticale, comme EDIT, dans la colonne droite
 * du cadre : rail en trame, pave noir place selon la position du
 * curseur dans le texte. Seules les deux cases qui changent sont
 * redessinees, sauf apres une boite ou un menu (all).
 */
static int thumb = -1;                  /* rangee du pave, -1 : a dessiner */

static void draw_scroll(int all)
{
    pos_t L = BLEN();
    int k;

    if (all || thumb < 0) {
        for (k = 0; k < TROWS; k++)
            scr_fill(TROW0 + k, SCOLS - 1, 1, G_SH, A_SBAR);
        thumb = -1;
    }
    k = L ? (cur >> 4) * (TROWS - 1) / ((L >> 4) + 1) : 0;    /* sans debordement */
    if (k == thumb) return;
    if (thumb >= 0)
        scr_fill(TROW0 + thumb, SCOLS - 1, 1, G_SH, A_SBAR);
    scr_fill(TROW0 + k, SCOLS - 1, 1, ' ', A_THUMB);
    thumb = k;
}

/* Nom du fichier centre dans le haut du cadre, en negatif */
static void draw_title(int all)
{
    static char last[SCOLS];
    char t[SCOLS], *p, *base;
    int n = 0;

    base = strchr(fname, ':');
    base = base ? base + 1 : fname;
    if (!*base) base = "sans-nom";
    t[n++] = ' ';
    for (p = base; *p && n < 30; p++)
        t[n++] = *p;
    if (dirty) { t[n++] = ' '; t[n++] = '*'; }
    t[n++] = ' ';
    t[n] = 0;
    if (!all && strcmp(t, last) == 0) return;
    strcpy(last, t);
    scr_fill(TROW0 - 1, 1, SCOLS - 2, G_H, A_FRAME);
    scr_puts(TROW0 - 1, (SCOLS - n) / 2, t, A_TITLE);
}

static void ensure_visible(void)
{
    pos_t rc, r, L = BLEN();
    int i, lim = trows + 1;             /* au-dela : "curseur loin" */

    if (top > L) top = L;
    if (neednorm) {
        top = row_start(top);
        neednorm = 0;
    }
    rc = row_start(cur);
    if (rc <= top) {
        top = rc;
        return;
    }
    r = top;
    i = 0;
    while (i < lim && r < rc) {
        rs[i++] = r;
        r = lay_row(r, -1);
    }
    if (r == rc) {
        rs[i] = r;
        if (i >= trows) top = rs[i - trows + 1];
        return;
    }
    /* curseur loin : on le place en bas d'ecran. On remonte paragraphe
       par paragraphe ; chacun est decoupe une seule fois, en gardant les
       debuts de ses dernieres rangees dans rs[] (en anneau). */
    top = rc;
    lim = trows - 1;                    /* rangees encore a trouver */
    while (lim > 0 && top > 0) {
        r = buf_rfind(top - 1, NL);
        r = (r == NOPOS) ? 0 : r + 1;   /* debut du paragraphe d'avant */
        for (i = 0; r < top; i++) {
            rs[i % TROWS] = r;
            r = lay_row(r, -1);
        }
        if (i >= lim) {
            top = rs[(i - lim) % TROWS];
            break;
        }
        top = rs[0];
        lim -= i;
    }
}

/*
 * Ce qui est a l'ecran. Une frappe ne change que les rangees a partir
 * de celle ou elle a lieu, et un simple deplacement du curseur n'en
 * change aucune (le curseur est dessine par-dessus) : on ne redessine
 * que ce qu'il faut. Une rangee coute pres de 10 000 cycles a dessiner,
 * soit un centieme de seconde ; la page entiere, un cinquieme.
 */
static pos_t shown[TROWS + 1];          /* debut des rangees affichees */
static pos_t shown_top = NOPOS;         /* NOPOS : l'ecran est a refaire */
static pos_t shown_sa, shown_sb;        /* selection affichee */
static pos_t edit_lo = NOPOS;           /* premiere position modifiee depuis */
static int shown_hot = -1;              /* lettres d'acces affichees */

/* Le texte a change a partir de p */
static void touched(pos_t p)
{
    if (p < edit_lo) edit_lo = p;
}

/* Dessine les rangees from a trows - 1 */
static void draw_rows(int from)
{
    pos_t r = from ? shown[from] : top, L = BLEN();
    int i;

    lay_cur = NOPOS;
    for (i = from; i < trows; i++) {
        shown[i] = r;
        if (r > L)
            scr_fill(TROW0 + i, TCOL0, TCOLS, ' ', A_TEXT);
        else
            r = lay_row(r, TROW0 + i);
    }
    shown[trows] = r;
    shown_top = top;
    shown_sa = lay_sa;
    shown_sb = lay_sb;
    edit_lo = NOPOS;
}

/* Place crow et ccol ; rend 0 si le curseur n'est pas dans la page */
static int find_cursor(void)
{
    int i;

    for (i = 0; i < trows; i++)
        if (shown[i] <= cur && cur < shown[i + 1]) {
            crow = i;
            ccol = col_of(shown[i], cur);
            return 1;
        }
    return 0;
}

/*
 * Compose tout l'ecran (sert aussi de fond aux menus : ui_paint). Le
 * plus souvent, le curseur est deja dans la page : on ne calcule pas
 * d'abord ou il se trouve. Sinon, ensure_visible() deplace le haut de
 * la page et on la redessine.
 */
static void compose(void)
{
    int from, over = scr_over;

    scr_begin();
    if (top > BLEN()) top = BLEN();
    if (neednorm) {
        top = row_start(top);
        neednorm = 0;
    }
    if (has_sel()) {
        lay_sa = sel_a();
        lay_sb = sel_b();
    } else
        lay_sa = lay_sb = 0;

    if (over || top != shown_top || lay_sa != shown_sa || lay_sb != shown_sb)
        from = 0;                       /* tout */
    else if (edit_lo == NOPOS || edit_lo >= shown[trows])
        from = trows;                   /* rien */
    else {                              /* a partir de la modification */
        for (from = 0; from < trows - 1 && shown[from + 1] <= edit_lo; from++)
            ;
        if (from > 0) from--;           /* la coupure d'avant peut changer */
    }
    if (cur < top) {                    /* inutile de dessiner cette page */
        ensure_visible();
        from = 0;
    }
    if (from < trows) draw_rows(from);
    if (!find_cursor()) {
        ensure_visible();
        draw_rows(0);
        if (!find_cursor()) crow = ccol = 0;
    }

    if (over) {                         /* une boite ou un menu est passe : */
        draw_frame();                   /* le cadre est a refaire */
        thumb = -1;
        scr_over = 0;
    }
    if (over || bar_hot != shown_hot) {
        mnu_bar(-1, bar_hot);
        shown_hot = bar_hot;
    }
    draw_title(over);
    draw_scroll(over);
    draw_status(over);
}

static void render(void)
{
    compose();
    scr_flush();
    scr_cursor(TROW0 + crow, TCOL0 + ccol);
    scr_shape(insmode);
}

/* ------------------------------------------------------- fichiers */

/* Boite d'erreur : un seul bouton, a valider (RETURN, Espace ou STOP) */
static void err_box(char *text)
{
    static char *ok[1] = { "OK" };

    dlg_box("Erreur", text, ok, 1, 0, 0);
    render();                   /* efface la boite meme si des touches attendent */
}

/* Entier non signe en decimal ; rend la fin de la chaine */
static char *utos(unsigned v, char *d)
{
    char t[6];
    int n = 0;

    do {
        t[n++] = (char)('0' + v % 10);
        v /= 10;
    } while (v);
    while (n) *d++ = t[--n];
    *d = 0;
    return d;
}

/* CTRL+P : a propos (version et memoire) */
static void about_box(void)
{
    static char *ok[1] = { "OK" };
    unsigned tu, ru, rc;
    char *q;

    buf_mem(&tu, &ru, &rc);
    strcpy(t, "ED version " ED_VERSION "\n\n"
              "Editeur de texte facon EDIT\n"
              "pour Commodore 64 (cc65)\n\n"
              "Texte    : ");
    q = utos(tu, t + strlen(t));
    *q++ = '/';
    q = utos(b_cap, q);
    strcpy(q, " octets\nReserves : ");
    q = utos(ru, q + strlen(q));
    *q++ = '/';
    q = utos(rc, q);
    strcpy(q, " octets");
    dlg_box("A propos de ED", t, ok, 1, 0, 0);
    render();
}

/* Le fichier nm existe deja (et ce n'est pas le document) : le remplacer ? */
static int confirm_overwrite(char *nm)
{
    static char *b[2] = { "Oui", "Non" };
    int r;

    if (strcmp(nm, fname) == 0 || !fio_exists(nm)) return 1;
    strcpy(t, nm);
    strcat(t, "\nexiste deja. Le remplacer ?");
    r = dlg_box("Enregistrer sous", t, b, 2, 1, 1);
    render();
    return r == 0;
}

static int do_save(int asname)
{
    char nm[NAMELEN], old[NAMELEN];

    strcpy(old, fname);
    if (asname || !fname[0]) {
        if (!fdl_saveas(fname, nm)) {
            render();
            return 0;
        }
        render();
        if (!confirm_overwrite(nm))
            return 0;
        strcpy(fname, nm);
    }
    say("Enregistrement...", 0);
    render();
    switch (fio_save(fname)) {
    case FIO_OK:
        break;
    case FIO_VERIFY:
        strcpy(fname, old);
        err_box("Le texte n'a PAS ete enregistre :\n"
                "la relecture a echoue.\n"
                "L'original est intact.");
        return 0;
    default:
        strcpy(fname, old);
        strcpy(t, "Le texte n'a PAS ete enregistre.\n"
                  "Disquette pleine ou protegee ?\n\n");
        strncat(t, fio_msg, 30);
        err_box(t);
        return 0;
    }
    dirty = 0;
    say("Texte enregistre", 0);
    return 1;
}

/* Texte modifie : rend 0 si l'on doit renoncer (Annuler) */
static int confirm_discard(void)
{
    static char *b[3] = { "Oui", "Non", "Annuler" };
    int r;

    if (!dirty) return 1;
    r = dlg_box("Modifications",
                "Le texte a ete modifie depuis\n"
                "le dernier enregistrement.\n\n"
                "L'enregistrer maintenant ?",
                b, 3, 0, 2);
    render();
    if (r == 2) return 0;
    if (r == 0) return do_save(0);
    return 1;
}

/* Rend 1 si le document courant a ete remplace */
static int load_file(char *name)
{
    int r;

    say("Lecture...", 0);
    render();
    r = fio_load(name);
    if (r == FIO_NOFILE) {
        say("Fichier introuvable", 1);
        return 0;
    }
    if (r == FIO_ERR && BLEN() == 0) {
        strcpy(t, "Lecture impossible.\n\n");
        strncat(t, fio_msg, 30);
        err_box(t);
        new_doc();
        fname[0] = 0;
        return 1;
    }
    strcpy(fname, name);
    new_doc();
    msg = 0;
    if (r == FIO_NOMEM || r == FIO_ERR) {
        fname[0] = 0;           /* ne pas ecraser l'original par un texte tronque */
        dirty = 1;
        if (r == FIO_NOMEM)
            err_box("Le fichier est trop grand :\n"
                    "seul son debut a ete charge.\n\n"
                    "Enregistrez-le sous un autre nom\n"
                    "pour ne pas ecraser l'original.");
        else
            err_box("Erreur de lecture : le fichier\n"
                    "n'a pas ete lu en entier.\n\n"
                    "Enregistrez-le sous un autre nom\n"
                    "pour ne pas ecraser l'original.");
    }
    return 1;
}

/* Les n octets en p forment-ils un mot entier ? */
static int whole_word(pos_t p, int n)
{
    return (p == 0 || !isword(buf_at(p - 1))) &&
           (p + n >= BLEN() || !isword(buf_at(p + n)));
}

/* Occurrence de findstr a partir de from, selon les options ; NOPOS si aucune */
static pos_t search(pos_t from)
{
    pos_t r;
    int n = strlen(findstr);

    for (;;) {
        r = buf_search(from, findstr, n, f_case);
        if (r == NOPOS || !f_word || whole_word(r, n)) return r;
        from = r + 1;
    }
}

/* Selectionne l'occurrence trouvee en r */
static void select_at(pos_t r, int n)
{
    anchor = NOPOS;
    set_cur(r);
    anchor = r;
    set_cur(r + n);
}

/* Texte propose dans les boites : la selection si elle est courte et
   sur une seule ligne, sinon le mot sous le curseur, sinon le dernier */
static void guess_find(void)
{
    pos_t a, b, p;
    int n = 0;

    if (has_sel()) {
        a = sel_a();
        b = sel_b();
    } else {
        a = cur;
        while (a > 0 && isword(buf_at(a - 1))) a--;
        b = a;
        while (b < BLEN() && isword(buf_at(b))) b++;
    }
    if (b <= a || b - a >= (pos_t)sizeof(findstr)) return;
    for (p = a; p < b; p++)
        if (buf_at(p) == NL) return;
    for (p = a; p < b; p++)
        findstr[n++] = (char)buf_at(p);
    findstr[n] = 0;
}

static struct dctl fctl[9];

static void fset(int i, int type, int row, int col, int w, char *text)
{
    struct dctl *c = fctl + i;

    memset(c, 0, sizeof(*c));
    c->type = type;
    c->row = row;
    c->col = col;
    c->w = w;
    c->text = text;
}

/*
 * Boite Chercher (rep = 0) ou Remplacer (rep = 1), comme dans EDIT.
 * Rend l'indice du bouton choisi : Chercher : 0 = OK ; Remplacer :
 * 0 = Verifier (chercher et verifier), 1 = Tout remplacer ; -1 = Annuler.
 */
static int find_box(int rep)
{
    struct dlg d;
    int r, i = 0, cb, ic, iw;

    guess_find();
    memset(&d, 0, sizeof(d));
    d.title = rep ? "Remplacer" : "Chercher";
    d.c = fctl;
    d.w = 38;
    fset(i++, DC_TEXT, 2, 2, 0, rep ? "Chercher  :" : "Chercher :");
    fset(i, DC_EDIT, 2, 14, 21, 0);
    fctl[i].buf = findstr;
    fctl[i++].max = sizeof(findstr) - 1;
    if (rep) {
        fset(i++, DC_TEXT, 5, 2, 0, "Remplacer :");
        fset(i, DC_EDIT, 5, 14, 21, 0);
        fctl[i].buf = repstr;
        fctl[i++].max = sizeof(repstr) - 1;
    }
    cb = rep ? 7 : 4;
    ic = i;
    fset(i, DC_CHECK, cb, 3, 0, "Majuscules/minuscules");
    fctl[i++].val = f_case;
    iw = i;
    fset(i, DC_CHECK, cb + 1, 3, 0, "Mot entier");
    fctl[i++].val = f_word;
    d.sep = cb + 3;
    d.h = d.sep + 3;
    if (rep) {
        fset(i++, DC_BTN, 0, 0, 0, "Verifier");
        fset(i++, DC_BTN, 0, 0, 0, "Tout");
    } else
        fset(i++, DC_BTN, 0, 0, 0, "OK");
    fset(i++, DC_BTN, 0, 0, 0, "Annuler");
    d.nc = i;
    d.def = rep ? i - 3 : i - 2;
    d.cancel = i - 1;
    d.focus = 1;
    r = dlg_run(&d);
    render();
    if (r == d.cancel || !findstr[0]) return -1;
    f_case = fctl[ic].val;
    f_word = fctl[iw].val;
    return r - d.def;
}

/* Chercher (again = 0 : boite d'abord) */
static void do_find(int again)
{
    pos_t start, r;

    if ((!again || !findstr[0]) && find_box(0) < 0)
        return;
    start = has_sel() ? sel_a() + 1 : cur;
    r = search(start);
    if (r == NOPOS) {
        r = search(0);
        if (r != NOPOS) say("Recherche reprise au debut", 0);
    }
    if (r == NOPOS) {
        say("Texte introuvable", 0);
        return;
    }
    select_at(r, strlen(findstr));
}

/* Insere n octets au curseur, sans memoriser pour l'annulation */
static int ins_raw(char *t, int n)
{
    if (n > 0 && !buf_ins(cur, t, n)) {
        say("Memoire pleine", 1);
        return 0;
    }
    need_norm(n);
    cur += n;
    dirty = 1;
    return 1;
}

/*
 * Remplace les occurrences comprises entre a et b (b : fin de la
 * derniere) par repstr. Une seule modification pour l'annulation :
 * le texte de [a, b) avant, et le meme passage apres. ask : demander
 * pour chacune (Oui / Non / Annuler). Rend le nombre de remplacements ;
 * *stop : Annuler choisi.
 */
static unsigned replace_range(pos_t a, pos_t b, int ask, int *stop)
{
    static char *btn[3] = { "Oui", "Non", "Annuler" };
    int n = strlen(findstr), rl = strlen(repstr), ch;
    unsigned count = 0;
    pos_t r = a;

    *stop = 0;
    u_begin(a, b, R_NONE);
    while ((r = search(r)) != NOPOS && r + n <= b) {
        if (ask) {
            select_at(r, n);
            render();
            dlg_avoid = TROW0 + crow;
            ch = dlg_box("Remplacer", "Remplacer cette occurrence ?", btn, 3, 0, 2);
            dlg_avoid = -1;
            if (ch == 2) { *stop = 1; break; }
            if (ch == 1) { r += n; continue; }
        }
        del_range(r, r + n);
        if (!ins_raw(repstr, rl)) { *stop = 1; break; }
        b += rl - n;
        r += rl;
        count++;
    }
    anchor = NOPOS;
    if (u_have) {
        if (count == 0)
            u_forget();
        else
            while (!st_set(ST_UINS, a, b))
                if (!hist_yield()) {
                    u_fail();
                    break;
                }
    }
    return count;
}

static void do_replace(void)
{
    int how, stop, n;
    pos_t last, r, start;
    unsigned count;

    how = find_box(1);
    if (how < 0) return;
    n = strlen(findstr);
    if (how == 1) {                     /* tout remplacer */
        r = search(0);
        if (r == NOPOS) {
            say("Texte introuvable", 0);
            return;
        }
        start = r;
        for (; r != NOPOS; r = search(r + n))
            last = r;
        count = replace_range(start, last + n, 0, &stop);
    } else {                            /* chercher et verifier, a partir */
        start = has_sel() ? sel_a() : cur;  /* du curseur, puis du debut */
        count = 0;
        if ((r = search(start)) != NOPOS) {
            for (last = r; (r = search(last + n)) != NOPOS; )
                last = r;
            count = replace_range(search(start), last + n, 1, &stop);
        } else
            stop = 0;
        if (!stop && start > 0 && (r = search(0)) != NOPOS && r + n <= start) {
            for (last = r; (r = search(last + n)) != NOPOS && r + n <= start; )
                last = r;
            count += replace_range(search(0), last + n, 1, &stop);
        }
        if (count == 0 && !stop && search(0) == NOPOS) {
            say("Texte introuvable", 0);
            return;
        }
    }
    utos(count, t);
    strcat(t, count > 1 ? " remplacements" : " remplacement");
    say(t, 0);
}

/* ---------------------------------------------------- aide : clavier */

static char *keys_txt[] = {
    "FICHIER",
    "  CTRL+N     Nouveau",
    "  CTRL+O     Ouvrir",
    "  CTRL+S     Enregistrer",
    "  Maj+CTRL+S Enregistrer sous",
    "  CTRL+Q     Quitter",
    "",
    "EDITION",
    "  CTRL+Z     Annuler",
    "  CTRL+Y     Refaire",
    "  Maj+CTRL+Z Refaire",
    "  CTRL+X     Couper",
    "  CTRL+C     Copier",
    "  CTRL+V     Coller",
    "  CTRL+A     Tout selectionner",
    "  CTRL+I     Insertion/rempl.",
    "",
    "RECHERCHE",
    "  CTRL+F     Chercher",
    "  CTRL+G, F3 Suivant",
    "  CTRL+H     Remplacer",
    "",
    "DEPLACEMENTS",
    "  CRSR       Caractere, rangee",
    "  HOME, CLR  Debut/fin rangee",
    "  F5, F7     Page prec./suiv.",
    "  CTRL+CRSR  Mot, paragraphe",
    "  CTRL+HOME  Debut du texte",
    "  CTRL+CLR   Fin du texte",
    "  Maj inverse le sens des CRSR",
    "",
    "SELECTION",
    "  C= + deplacement",
    "  RUN/STOP   Deselectionne",
    "",
    "EFFACEMENT",
    "  DEL        Caractere a gauche",
    "  INST       Caractere a droite",
    "  CTRL+DEL   Mot a gauche",
    "  CTRL+INST  Mot a droite",
    "",
    "MENUS ET BOITES",
    "  C=, F8     Barre de menus",
    "  C=+F,E,R,A Ouvre un menu",
    "  <-, Maj+<- Elem. suiv./prec.",
    "  RUN/STOP   Annuler",
    "  F1         Cette liste",
    "  CTRL+P     A propos de ED"
};

static void keys_box(void)
{
    struct dlg d;
    struct dctl c[2];

    memset(&d, 0, sizeof(d));
    memset(c, 0, sizeof(c));
    c[0].type = DC_LIST;
    c[0].row = 1;
    c[0].col = 1;
    c[0].w = 36;
    c[0].h = 17;
    c[0].item = keys_txt;
    c[0].n = sizeof(keys_txt) / sizeof(keys_txt[0]);
    c[0].ro = 1;
    c[1].type = DC_BTN;
    c[1].text = "OK";
    d.title = "Clavier";
    d.w = 38;
    d.h = 21;
    d.sep = 18;
    d.c = c;
    d.nc = 2;
    d.def = 1;
    d.cancel = 1;
    d.focus = 0;
    dlg_run(&d);
    render();
}

/* -------------------------------------------------- presse-papiers */

static int do_copy(void)
{
    pos_t a, b;

    if (!has_sel()) {
        say("Aucune selection", 0);
        return 0;
    }
    a = sel_a();
    b = sel_b();
    while (!buf_setclip(a, b))
        if (!hist_yield()) {
            say("Selection trop grande", 1);
            return 0;
        }
    return 1;
}

static void do_paste(void)
{
    pos_t done;
    int hadsel = has_sel();

    if (buf_cliplen() == 0) return;
    if (hadsel) {
        u_begin(sel_a(), sel_b(), R_NONE);
        del_sel();
    } else
        u_begin(cur, cur, R_NONE);
    done = ins_store(ST_CLIP);
    if (done == 0) {
        if (!hadsel) u_forget();        /* rien n'a change */
    } else if (u_have) {
        while (!st_copy(ST_UINS, ST_CLIP, done))
            if (!hist_yield()) {
                u_fail();
                break;
            }
    }
}

/* -------------------------------------------------------- commandes */

/* Commande disponible ? (les autres sont grisees dans les menus) */
static int cmd_ok(int cmd)
{
    switch (cmd) {
    case C_CUT:
    case C_COPY:
    case C_CLEAR:    return has_sel();
    case C_PASTE:    return buf_cliplen() > 0;
    case C_FINDNEXT: return findstr[0] != 0;
    case C_UNDO:     return (u_have && !u_undone) || jn_len(ST_JRN) > 0;
    case C_REDO:     return (u_have && u_undone) || jn_len(ST_RED) > 0;
    }
    return cmd != C_NONE;
}

static void do_open(void)
{
    char nm[NAMELEN];

    /* le nom d'abord, puis le sort du texte en cours :
       Annuler ne doit rien avoir touche */
    if (!fdl_open(nm)) {
        render();
        return;
    }
    render();
    if (!fio_exists(nm)) {
        say("Fichier introuvable", 1);
        return;
    }
    if (confirm_discard())
        load_file(nm);
}

static void handle(int k, int shift)
{
    int cmd = key_cmd(k), keepgoal = 0, m;
    pos_t p;

    u_keep = 0;
    if ((m = mnu_alt(k)) >= 0 || cmd == C_MENU) {
        cmd = mnu_run(m);                   /* menus : la commande choisie */
        shift = 0;
        render();
        if (cmd == C_NONE) {
            u_keep = u_run != R_NONE;       /* le groupe de frappe continue */
            return;
        }
    }
    switch (cmd) {
    case C_NONE:
        if (printable(k)) type_char(k);
        break;
    case C_LEFT:
        if (!shift && has_sel()) { p = sel_a(); anchor = NOPOS; set_cur(p); }
        else move_to(cur ? cur - 1 : 0, shift);
        break;
    case C_RIGHT:
        if (!shift && has_sel()) { p = sel_b(); anchor = NOPOS; set_cur(p); }
        else move_to(cur + 1, shift);
        break;
    case C_UP:       line_up(shift);   keepgoal = 1; break;
    case C_DOWN:     line_down(shift); keepgoal = 1; break;
    case C_PGUP:     page_up(shift);   keepgoal = 1; break;
    case C_PGDN:     page_down(shift); keepgoal = 1; break;
    case C_HOME:     move_to(row_start(cur), shift); break;
    case C_END:      move_to(row_end(cur), shift); break;
    case C_TOP:      move_to(0, shift); break;
    case C_BOTTOM:   move_to(BLEN(), shift); break;
    case C_WLEFT:    move_to(word_left(cur), shift); break;
    case C_WRIGHT:   move_to(word_right(cur), shift); break;
    case C_PARUP:    move_to(para_up(cur), shift); break;
    case C_PARDOWN:  move_to(para_down(cur), shift); break;
    case C_BKSP:
        if (has_sel()) del_sel_rec();
        else if (cur > 0) bksp_char();
        break;
    case C_DEL:
        if (has_sel()) del_sel_rec();
        else if (cur < BLEN()) del_char();
        break;
    case C_CLEAR:    del_sel_rec(); break;
    case C_WBKSP:
        if (has_sel()) del_sel_rec();
        else del_rec(word_left(cur), cur);
        break;
    case C_WDEL:
        if (has_sel()) del_sel_rec();
        else del_rec(cur, word_right(cur));
        break;
    case C_ENTER:    type_char(NL); break;
    case C_INS:      insmode = !insmode; break;
    case C_ESC:      anchor = NOPOS; break;
    case C_SELALL:   anchor = 0; set_cur(BLEN()); break;
    case C_COPY:     do_copy(); break;
    case C_CUT:      if (do_copy()) del_sel_rec(); break;
    case C_PASTE:    do_paste(); break;
    case C_FIND:     do_find(0); break;
    case C_FINDNEXT: do_find(1); break;
    case C_REPLACE:  do_replace(); break;
    case C_SAVE:     do_save(shift); break;     /* Maj : enregistrer sous */
    case C_SAVEAS:   do_save(1); break;
    case C_OPEN:     do_open(); break;
    case C_NEW:
        if (confirm_discard()) {
            buf_reset();
            fname[0] = 0;
            new_doc();
        }
        break;
    case C_QUIT:
        if (confirm_discard()) quit = 1;
        break;
    case C_UNDO:     do_undo(shift); break;     /* Maj : refaire */
    case C_REDO:     do_undo(1); break;
    case C_KEYS:     keys_box(); break;
    case C_ABOUT:    about_box(); break;
    }
    if (!keepgoal) goal = -1;
    if (!u_keep) u_run = R_NONE;        /* le groupe de frappe est clos */
}

int main(void)
{
    int k, shift;

    kbd_init();                         /* masque le KERNAL (voir ed.h) */
    if (!buf_init()) {
        kbd_done();
        return 1;
    }
    scr_init();
    trows = TROWS;
    lay_w = LAYW;
    ui_paint = compose;
    mnu_enabled = cmd_ok;

    fname[0] = 0;
    msg = 0;
    new_doc();

    while (!quit) {
        k = 0;
        if (!kbd_pending()) {
            render();
            while (!kbd_pending()) {    /* attente du clavier */
                if (kbd_alttap()) {     /* C= seul : la barre de menus */
                    k = K_ALTTAP;
                    break;
                }
                if (kbd_altdown() != bar_hot) { /* C= enfonce ou relache : */
                    bar_hot = kbd_altdown();    /* les lettres d'acces */
                    render();                   /* s'allument ou s'eteignent */
                }
                if (msg && !msg_warn && kbd_ticks() - msg_t >= T_MSG) {
                    msg = 0;            /* l'information a assez dure */
                    render();
                }
                scr_blink();
            }
        }
        bar_hot = 0;
        if (k) shift = 0;
        else k = kbd_get(&shift);
        msg = 0;
        handle(k, shift);
    }

    scr_done();                         /* scr.c est en $E000 : avant */
    buf_done();
    kbd_done();                         /* ...que le KERNAL ne revienne */
    cbm_k_bsout(147);                   /* ecran efface, curseur en haut */
    cbm_k_bsout(142);                   /* jeu majuscules, comme au BASIC */
    return 0;
}
