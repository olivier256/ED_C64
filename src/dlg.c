/*
 * dlg.c - Boites de dialogue modales en mode texte, facon EDIT
 *
 * Deux sortes de boites, dessinees par-dessus l'image en cours (scr_*),
 * avec une ombre. Elles ne connaissent rien de l'editeur : elles
 * n'utilisent que scr.c pour dessiner et kbd.c pour lire les touches.
 * L'appelant redessine l'ecran apres coup.
 *
 * dlg_box() : un message et une rangee de boutons.
 *   title : titre, sur la bordure haute ("Erreur" : en rouge)
 *   text  : lignes de texte separees par '\n' (8 lignes au plus)
 *   btn   : libelles des boutons ; la premiere lettre sert de raccourci
 *   def   : bouton choisi au depart
 *   esc   : indice rendu par RUN/STOP
 *   RETURN ou Espace valident le bouton choisi ; <-, CRSR droite et
 *   bas passent au suivant, Maj+<-, CRSR gauche et haut au precedent ;
 *   la premiere lettre d'un bouton le valide d'un coup (sauf s'il n'y
 *   a qu'un bouton : seuls RETURN, Espace et RUN/STOP comptent alors).
 *   Le tampon clavier est vide a l'ouverture : des touches frappees
 *   pendant que la boite apparait ne doivent pas repondre a sa place.
 *
 * dlg_run() : boite faite d'elements (struct dctl, voir ed.h) :
 *   textes, champs de saisie, cases a cocher, listes et boutons.
 *   <- / Maj+<- : element suivant / precedent (Tab / Maj+Tab sur PC).
 *   RETURN : bouton actif, sinon bouton par defaut. RUN/STOP : bouton
 *   Annuler. Sur un bouton ou une case, les fleches passent a l'element
 *   voisin, Espace actionne. Les boutons sont places automatiquement
 *   sur la rangee qui suit le trait (d->sep), a intervalles reguliers.
 *   Un hook optionnel est appele quand on valide (DE_ENTER) et quand
 *   l'element choisi d'une liste change (DE_MOVE).
 *
 * dlg_avoid : rangee d'ecran que la boite ne doit pas couvrir (le texte
 * trouve, pendant un remplacement), ou -1 : la boite est alors centree.
 */

#include <string.h>
#include <ctype.h>
#include "ed.h"

#define MAXLIN  8
#define MAXBTN  4

int dlg_avoid = -1;
void (*ui_paint)(void) = 0;

/* Aide dans la barre d'etat (ed.c devra la redessiner : scr_over) */
void st_hint(char *s)
{
    scr_over = 1;
    scr_fill(SROW, 0, SCOLS, ' ', A_STAT);
    scr_puts(SROW, 1, s, A_STAT);
}

/* Place une boite de h rangees (ombre comprise) : centree, ou bien
   au-dessous ou au-dessus de la rangee dlg_avoid */
static int place_row(int h)
{
    int r0 = (SROWS - 1 - h) / 2;

    if (r0 < 1) r0 = 1;
    if (dlg_avoid >= 0 && dlg_avoid >= r0 && dlg_avoid < r0 + h + 1) {
        if (dlg_avoid + 2 + h < SROWS - 1)
            r0 = dlg_avoid + 2;
        else if (dlg_avoid - 2 - h >= 1)
            r0 = dlg_avoid - 2 - h;
    }
    return r0;
}

/* Cadre, titre et trait au-dessus des boutons (rangee sep, 0 : aucun) */
static void frame(int r0, int c0, int h, int w, char *title, int sep)
{
    int tl = strlen(title), c, ta;

    scr_box(r0, c0, h, w, A_DLG);
    if (sep) {
        scr_fill(r0 + sep, c0, w, G_H, A_DLG);
        scr_fill(r0 + sep, c0, 1, G_LT, A_DLG);
        scr_fill(r0 + sep, c0 + w - 1, 1, G_RT, A_DLG);
    }
    if (tl) {
        ta = strcmp(title, "Erreur") == 0 ? A_DERR : A_DLG;
        c = c0 + (w - tl - 2) / 2;
        scr_fill(r0, c, tl + 2, ' ', ta);
        scr_puts(r0, c + 1, title, ta);
    }
}

/* Bouton "< libelle >" ; actif : crochets en blanc */
static void button(int r, int c, char *s, int focus, int hot)
{
    scr_puts(r, c, "< ", A_DLG);
    scr_puts(r, c + 2, s, A_DLG);
    scr_puts(r, c + 2 + strlen(s), " >", A_DLG);
    if (focus) {
        scr_attr(r, c, 1, A_DBDEF);
        scr_attr(r, c + 3 + strlen(s), 1, A_DBDEF);
    }
    if (hot)
        scr_attr(r, c + 2, 1, A_MHOT);
}

/* ============================================================ dlg_box */

int dlg_box(char *title, char *text, char *btn[], int nbtn, int def, int esc)
{
    char *line[MAXLIN], *p, t[SCOLS + 1];
    int len[MAXLIN], bx[MAXBTN];
    int nl = 0, i, k, sh, w, h, r0, c0, c, rb, tl, bw, mw = 0, sel = def;

    while (kbd_pending())
        kbd_get(&sh);

    p = text;                           /* decoupage du texte en lignes */
    for (;;) {
        line[nl] = p;
        len[nl] = 0;
        while (*p && *p != '\n') {
            p++;
            len[nl]++;
        }
        if (len[nl] > mw) mw = len[nl];
        nl++;
        if (!*p || nl == MAXLIN) break;
        p++;
    }

    bw = 2 * (nbtn - 1);                /* largeur de la rangee de boutons */
    for (i = 0; i < nbtn; i++)
        bw += strlen(btn[i]) + 4;       /* "< libelle >" */
    tl = strlen(title);
    w = mw > bw ? mw : bw;
    if (tl + 6 > w) w = tl + 6;
    w += 4;
    if (w > SCOLS - 2) w = SCOLS - 2;
    h = nl + 6;                         /* bordures, marges, trait, boutons */
    r0 = place_row(h);
    c0 = (SCOLS - w) / 2 - 1;
    if (c0 < 0) c0 = 0;
    rb = r0 + h - 2;

    for (;;) {
        scr_begin();
        frame(r0, c0, h, w, title, h - 3);
        for (i = 0; i < nl; i++) {      /* texte */
            k = len[i] < w - 4 ? len[i] : w - 4;
            memcpy(t, line[i], k);
            t[k] = 0;
            scr_puts(r0 + 2 + i, c0 + 2, t, A_DLG);
        }
        c = c0 + (w - bw) / 2;          /* boutons */
        for (i = 0; i < nbtn; i++) {
            button(rb, c, btn[i], i == sel, nbtn > 1);
            bx[i] = c;
            c += strlen(btn[i]) + 6;
        }
        scr_shadow(r0, c0, h, w);
        st_hint(nbtn > 1 ? "RETURN=Executer STOP=Annuler <-=Suivant"
                         : "RETURN=OK");
        scr_cursor(rb, bx[sel] + 2);
        scr_flush();

        if (kbd_wait()) continue;       /* C= seul : sans effet ici */
        k = kbd_get(&sh);
        if (k == K_ENTER || k == ' ')
            return sel;
        if (k == K_ESC)
            return esc;
        if (k == K_TAB || k == K_RIGHT || k == K_DOWN)
            sel = (sel + 1) % nbtn;
        else if (k == K_STAB || k == K_LEFT || k == K_UP)
            sel = (sel + nbtn - 1) % nbtn;
        else if (nbtn > 1 && printable(k))
            for (i = 0; i < nbtn; i++)
                if (toupper(k) == toupper((unsigned char)btn[i][0]))
                    return i;
    }
}

/* ============================================================ dlg_run */

/*
 * Etat propre a chaque sorte d'element, range dans struct dctl :
 *   DC_EDIT : val = position du curseur, top = premier caractere
 *             visible, ro = 1 tant que tout le texte est selectionne
 *             (la frappe le remplace, comme dans EDIT)
 *   DC_LIST : val = element choisi, top = premier element visible
 */

static int r0, c0;                      /* coin de la boite en cours */

/* Liste : rangees d'elements visibles */
static int lrows(struct dctl *c) { return c->h - 2; }

/* Ramene l'element choisi dans la partie visible */
static void lshow(register struct dctl *c)
{
    int nr = lrows(c);

    if (c->val >= c->n) c->val = c->n - 1;
    if (c->val < 0) c->val = 0;
    if (c->ro) {
        if (c->top > c->n - nr) c->top = c->n - nr;
        if (c->top < 0) c->top = 0;
    } else {
        if (c->val < c->top) c->top = c->val;
        if (c->val >= c->top + nr) c->top = c->val - nr + 1;
    }
}

/* Barre de defilement verticale (rangees r..r+n-1) : rail et pave */
static void sbar(int r, int c, int n, int pos, int max)
{
    int k, i;

    if (n < 1) return;
    k = max > 0 ? pos * (n - 1) / max : 0;
    if (k > n - 1) k = n - 1;
    for (i = 0; i < n; i++)
        scr_fill(r + i, c, 1, G_SH, A_DLG);
    scr_fill(r + k, c, 1, ' ', A_THUMB);
}

/* Dessine un element ; rend la position du curseur s'il est actif */
static void draw_ctl(register struct dctl *c, int focus, int *cr, int *cc)
{
    int r = r0 + c->row, col = c0 + c->col, i, j, k, a, nr;
    char t[SCOLS + 1];

    switch (c->type) {
    case DC_TEXT:
        k = strlen(c->text);
        if (c->w > 0 && k > c->w) k = c->w;
        memcpy(t, c->text, k);
        t[k] = 0;
        if (c->w > 0) scr_fill(r, col, c->w, ' ', A_DLG);
        scr_puts(r, col, t, A_DLG);
        break;

    case DC_EDIT:
        scr_box(r - 1, col - 1, 3, c->w + 2, A_DLG);
        k = strlen(c->buf);
        for (i = 0; i < c->w; i++) {
            j = c->top + i;
            a = (c->ro && j < k) ? A_DFSEL : A_DLG;
            scr_fill(r, col + i, 1, j < k ? (unsigned char)c->buf[j] : ' ', a);
        }
        if (focus) {
            *cr = r;
            *cc = col + c->val - c->top;
        }
        break;

    case DC_CHECK:
        scr_puts(r, col, c->val ? "[X] " : "[ ] ", A_DLG);
        scr_puts(r, col + 4, c->text, A_DLG);
        if (focus) {
            *cr = r;
            *cc = col + 1;
        }
        break;

    case DC_LIST:
        scr_box(r, col, c->h, c->w, A_DLG);
        nr = lrows(c);
        lshow(c);
        for (i = 0; i < nr; i++) {
            j = c->top + i;
            scr_fill(r + 1 + i, col + 1, c->w - 3, ' ', A_DLG);
            if (j >= c->n) continue;
            k = c->w - 5;
            strncpy(t, c->item[j], k);
            t[k] = 0;
            a = A_DLG;
            if (j == c->val && !c->ro && focus)
                a = A_DLSEL;
            scr_puts(r + 1 + i, col + 2, t, a);
            if (j == c->val && focus) {
                *cr = r + 1 + i;
                *cc = col + 2;
            }
        }
        if (c->ro)
            sbar(r + 1, col + c->w - 2, nr, c->top, c->n - nr);
        else
            sbar(r + 1, col + c->w - 2, nr, c->val, c->n - 1);
        if (focus && (c->ro || c->n == 0)) {
            *cr = r + 1;
            *cc = col + 2;
        }
        break;

    case DC_BTN:
        button(r, col, c->text, focus, 0);
        if (focus) {
            *cr = r;
            *cc = col + 2;
        }
        break;
    }
}

static int focusable(struct dctl *c)
{
    return c->type != DC_TEXT;
}

static void set_focus(struct dlg *d, int i)
{
    struct dctl *c = d->c + i;

    d->focus = i;
    if (c->type == DC_EDIT) {           /* tout le texte selectionne */
        c->ro = 1;
        c->val = strlen(c->buf);
        c->top = c->val > c->w - 1 ? c->val - c->w + 1 : 0;
    }
}

static void next_focus(struct dlg *d, int dir)
{
    int i = d->focus;

    do
        i = (i + dir + d->nc) % d->nc;
    while (!focusable(d->c + i));
    set_focus(d, i);
}

/* Change le texte d'un champ (tout selectionne, curseur a la fin) */
void dlg_fset(struct dctl *c, char *s)
{
    strncpy(c->buf, s, c->max);
    c->buf[c->max] = 0;
    c->val = strlen(c->buf);
    c->top = c->val > c->w - 1 ? c->val - c->w + 1 : 0;
    c->ro = 1;
}

/* Touche pour un champ de saisie ; rend 1 si elle a servi */
static int edit_key(register struct dctl *c, int k)
{
    int n = strlen(c->buf);

    if (printable(k)) {
        if (c->ro) {
            c->buf[0] = 0;
            c->val = n = 0;
            c->top = 0;
            c->ro = 0;
        }
        if (n >= c->max) return 1;
        memmove(c->buf + c->val + 1, c->buf + c->val, n - c->val + 1);
        c->buf[c->val++] = (char)k;
    } else if (k == K_BKSP) {
        if (c->ro) {
            c->buf[0] = 0;
            c->val = 0;
        } else if (c->val > 0) {
            memmove(c->buf + c->val - 1, c->buf + c->val, n - c->val + 1);
            c->val--;
        }
    } else if (k == K_DEL) {
        if (c->ro) {
            c->buf[0] = 0;
            c->val = 0;
        } else if (c->val < n)
            memmove(c->buf + c->val, c->buf + c->val + 1, n - c->val);
    } else if (k == K_LEFT) {
        if (!c->ro && c->val > 0) c->val--;
    } else if (k == K_RIGHT) {
        if (!c->ro && c->val < n) c->val++;
    } else if (k == K_HOME) {
        c->val = 0;
    } else if (k == K_END) {
        c->val = n;
    } else
        return 0;
    c->ro = 0;
    if (c->val < c->top) c->top = c->val;
    if (c->val > c->top + c->w - 1) c->top = c->val - c->w + 1;
    return 1;
}

/* Touche pour une liste ; rend 1 si elle a servi (*moved : choix change) */
static int list_key(register struct dctl *c, int k, int *moved)
{
    int old = c->val, nr = lrows(c), step, i;

    step = nr - 1;
    if (step < 1) step = 1;
    if (c->ro) {                        /* lecture seule : on fait defiler */
        if (k == K_UP) c->top--;
        else if (k == K_DOWN) c->top++;
        else if (k == K_PGUP) c->top -= step;
        else if (k == K_PGDN) c->top += step;
        else if (k == K_HOME || k == K_CHOME) c->top = 0;
        else if (k == K_END || k == K_CEND) c->top = c->n;
        else return 0;
        lshow(c);
        return 1;
    }
    if (c->n == 0) return 0;
    if (k == K_UP) c->val--;
    else if (k == K_DOWN) c->val++;
    else if (k == K_PGUP) c->val -= step;
    else if (k == K_PGDN) c->val += step;
    else if (k == K_HOME || k == K_CHOME) c->val = 0;
    else if (k == K_END || k == K_CEND) c->val = c->n - 1;
    else if (printable(k) && k != ' ') {    /* element suivant qui commence par k */
        for (i = 1; i <= c->n; i++)
            if (toupper((unsigned char)c->item[(old + i) % c->n][0]) == toupper(k)) {
                c->val = (old + i) % c->n;
                break;
            }
    } else
        return 0;
    if (c->val < 0) c->val = 0;
    if (c->val >= c->n) c->val = c->n - 1;
    lshow(c);
    *moved = c->val != old;
    return 1;
}

/* Boutons repartis sur la rangee qui suit le trait */
static void place_buttons(struct dlg *d)
{
    int i, nb = 0, tot = 0, gap, c;

    for (i = 0; i < d->nc; i++)
        if (d->c[i].type == DC_BTN) {
            nb++;
            tot += strlen(d->c[i].text) + 4;
        }
    if (!nb) return;
    gap = (d->w - 2 - tot) / (nb + 1);
    if (gap < 1) gap = 1;
    c = 1 + gap;
    for (i = 0; i < d->nc; i++)
        if (d->c[i].type == DC_BTN) {
            d->c[i].row = d->sep + 1;
            d->c[i].col = c;
            c += strlen(d->c[i].text) + 4 + gap;
        }
}

/* Bouton i actionne : rend 1 si la boite doit se fermer */
static int press(struct dlg *d, int i)
{
    if (i == d->cancel || !d->hook) return 1;
    return d->hook(d, DE_ENTER, i);
}

int dlg_run(struct dlg *d)
{
    struct dctl *c;
    int i, k, sh, cr, cc, moved;

    place_buttons(d);
    r0 = place_row(d->h);
    c0 = (SCOLS - d->w) / 2 - 1;
    if (c0 < 0) c0 = 0;
    if (!focusable(d->c + d->focus)) next_focus(d, 1);
    else set_focus(d, d->focus);

    for (;;) {
        scr_begin();
        frame(r0, c0, d->h, d->w, d->title, d->sep);
        cr = r0 + 1;
        cc = c0 + 1;
        for (i = 0; i < d->nc; i++)
            draw_ctl(d->c + i, i == d->focus, &cr, &cc);
        scr_shadow(r0, c0, d->h, d->w);
        st_hint("RETURN=Executer STOP=Annuler <-=Suivant");
        scr_cursor(cr, cc);
        scr_flush();

        if (kbd_wait()) continue;       /* C= seul : sans effet ici */
        k = kbd_get(&sh);
        c = d->c + d->focus;
        moved = 0;

        if (k == K_ESC)
            return d->cancel;
        if (k == K_TAB) { next_focus(d, 1); continue; }
        if (k == K_STAB) { next_focus(d, -1); continue; }
        if (k == K_ENTER) {
            if (c->type == DC_BTN) {
                if (press(d, d->focus)) return d->focus;
            } else if (!d->hook || d->hook(d, DE_ENTER, d->focus))
                return d->def;
            continue;
        }
        switch (c->type) {
        case DC_EDIT:
            edit_key(c, k);
            break;
        case DC_LIST:
            if (list_key(c, k, &moved) && moved && d->hook)
                d->hook(d, DE_MOVE, d->focus);
            break;
        case DC_CHECK:
            if (k == ' ') c->val = !c->val;
            else if (k == K_UP || k == K_LEFT) next_focus(d, -1);
            else if (k == K_DOWN || k == K_RIGHT) next_focus(d, 1);
            break;
        case DC_BTN:
            if (k == ' ') {
                if (press(d, d->focus)) return d->focus;
            } else if (k == K_UP || k == K_LEFT) next_focus(d, -1);
            else if (k == K_DOWN || k == K_RIGHT) next_focus(d, 1);
            break;
        }
    }
}
