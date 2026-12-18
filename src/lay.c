/*
 * lay.c - Decoupage du texte en rangees d'ecran (retour a la ligne)
 *
 * Le texte est un flux d'octets PETSCII ; RETURN (NL) separe les
 * paragraphes. Une rangee commence a une position s et s'arrete :
 *   - apres un NL (fin de paragraphe) ;
 *   - sinon, quand le caractere suivant ne tient plus dans lay_w
 *     colonnes : on coupe juste apres le dernier espace de la rangee ;
 *     si ce caractere est lui-meme un espace, il reste en bout de
 *     rangee ; s'il n'y a aucun espace, on coupe net.
 * La fin du texte se comporte comme un NL virtuel en position L :
 * la derniere rangee renvoie L + 1.
 *
 * lay_row() sert a la fois a l'affichage (srow >= 0 : rangee d'ecran
 * ou dessiner) et aux deplacements (srow < 0) : les deux suivent donc
 * la meme regle. Pas de tabulation : le PETSCII n'en a pas.
 */

#include "ed.h"

int  lay_w = LAYW;          /* largeur de coupure */
pos_t lay_cur = NOPOS;      /* position du curseur a reperer */
pos_t lay_sa = 0, lay_sb = 0; /* selection [lay_sa, lay_sb) */
int  lay_curcol = -1;       /* colonne du curseur si dans la rangee */

/*
 * C'est la boucle la plus parcourue d'ED : a chaque frappe, elle passe
 * sur tous les caracteres visibles, et sur ceux qui menent au curseur.
 * Elle travaille donc par morceaux : un morceau est une suite d'octets
 * contigus en memoire (buf_span), limitee a ce qui peut encore tenir
 * dans la rangee ; dans un morceau, l'indice i tient sur 8 bits. Ses
 * variables sont statiques ou en page zero (register) : avec cc65, une
 * variable sur la pile C coute plusieurs fois plus cher.
 */
pos_t lay_row(pos_t s, int srow)
{
    register unsigned char *p, *oc, *oa;
    static pos_t pos, L, last, e, cu;
    static unsigned n;
    static unsigned char col, lastcol, fill, cc, c, a, w, draw, sel, i, k, ci;

    oc = oa = 0;
    draw = srow >= 0;
    if (draw) {
        oc = VRAM + rowoff[srow] + TCOL0;
        oa = CRAM + rowoff[srow] + TCOL0;
    }
    pos = s;
    L = BLEN();
    last = NOPOS;
    sel = draw && lay_sa < lay_sb;
    w = lay_w;
    col = lastcol = 0;
    cc = 0xFF;
    a = A_TEXT;
    for (;;) {
        if (pos >= L) {                 /* fin du texte */
            if (pos == lay_cur) cc = col;
            e = L + 1;
            fill = col;
            break;
        }
        p = buf_span(pos, &n);
        k = w + 1 - col;                /* au plus une case de trop */
        if (n < k) k = (unsigned char)n;
        cu = lay_cur - pos;             /* le curseur dans ce morceau ? */
        ci = cu < k ? (unsigned char)cu : 0xFF;
        for (i = 0; i < k; i++) {
            c = p[i];
            if (i == ci) cc = col;
            if (sel) a = (pos + i >= lay_sa && pos + i < lay_sb) ? A_SEL : A_TEXT;

            if (c == NL) {
                fill = col;
                if (draw && a == A_SEL) {   /* fin de paragraphe selectionnee */
                    oc[col] = ' ' | R;
                    oa[col] = C_LGREY;
                    fill = col + 1;
                }
                e = pos + i + 1;
                goto done;
            }

            if (col >= w) {             /* ne tient plus */
                if (c == ' ') {
                    fill = col;
                    if (draw) {
                        oc[col] = (a & R) | ' ';
                        oa[col] = a & 15;
                        fill = col + 1;
                    }
                    e = pos + i + 1;
                } else if (last != NOPOS && last > s) {
                    e = last;
                    fill = lastcol;
                } else if (pos + i == s) {  /* cas degenere : avancer quand meme */
                    e = s + 1;
                    fill = col;
                } else {
                    e = pos + i;        /* mot plus long que la rangee */
                    fill = col;
                }
                goto done;
            }

            if (draw) {
                oc[col] = p2s[c] ^ (a & R);
                oa[col] = a & 15;
            }
            col++;
            if (c == ' ') {
                last = pos + i + 1;
                lastcol = col;
            }
        }
        pos += k;
    }
done:
    if (draw)
        for (; fill < TCOLS; fill++) {
            oc[fill] = ' ';
            oa[fill] = A_TEXT;
        }
    if (cc != 0xFF && lay_cur >= s && lay_cur < e)
        lay_curcol = cc;
    return e;
}

/* Debut de la rangee qui contient la position p */
pos_t row_start(pos_t p)
{
    pos_t r, e;

    r = buf_rfind(p, NL);               /* debut du paragraphe */
    r = (r == NOPOS) ? 0 : r + 1;
    for (;;) {
        e = lay_row(r, -1);
        if (p < e) return r;
        r = e;
    }
}

/* Colonne d'affichage de p dans la rangee qui commence en r */
int col_of(pos_t r, pos_t p)
{
    pos_t save = lay_cur;
    int c;

    lay_cur = p;
    lay_curcol = -1;
    lay_row(r, -1);
    c = lay_curcol;
    lay_cur = save;
    return c < 0 ? 0 : c;
}

/* Position de la rangee r la plus proche de la colonne goal */
pos_t pos_at_col(pos_t r, int goal)
{
    pos_t e, L = BLEN(), last, pos;
    int col = 0;

    e = lay_row(r, -1);
    last = (e > L) ? L : e - 1;
    for (pos = r; pos < last; pos++) {
        if (col + 1 > goal) break;
        col++;
    }
    return pos;
}
