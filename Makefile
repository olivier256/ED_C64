# Makefile - ED pour Commodore 64 (assembleur 6502, ca65/ld65 de cc65)
#
#   make            construit ed.prg et ed.d64
#   make run        lance ed.d64 dans VICE (x64sc)
#   make clean
#
# Il faut cc65 (brew install cc65 : on n'utilise que ca65 et ld65) et,
# pour l'image de disquette et l'emulateur, VICE (brew install vice :
# c1541 et x64sc).

CA65    = ca65
LD65    = ld65
C1541   = c1541
X64     = x64sc

# Dans l'ordre de la memoire : main.s d'abord (en-tete BASIC)
MOD     = main scr kbd buf lay mnu dlg cmd fio fdl
OBJ     = $(addprefix obj/,$(addsuffix .o,$(MOD)))

all: ed.d64

obj:
	mkdir -p obj

obj/%.o: src/%.s src/ed.inc | obj
	$(CA65) -t c64 -g -o $@ $<

ed.prg: $(OBJ) ed.cfg
	$(LD65) -C ed.cfg -m ed.map -Ln ed.lbl -o $@ $(OBJ)

ed.d64: ed.prg exemple.seq
	rm -f $@
	$(C1541) -format "ed c64,ed" d64 $@ \
	    -write ed.prg ed \
	    -write exemple.seq "lisez-moi,s" >/dev/null

run: ed.d64
	$(X64) -autostart ed.d64

clean:
	rm -rf obj ed.prg ed.d64 ed.map ed.lbl
