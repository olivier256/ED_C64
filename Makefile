# Makefile - ED pour Commodore 64 (cc65)
#
#   make            construit ed.prg et ed.d64
#   make run        lance ed.d64 dans VICE (x64sc)
#   make clean
#
# Il faut cc65 (brew install cc65) et, pour l'image de disquette et
# l'emulateur, VICE (brew install vice : c1541 et x64sc).

CC65    = cc65
CA65    = ca65
LD65    = ld65
C1541   = c1541
X64     = x64sc
CFLAGS  = -t c64 -O -Or

# Modules dont le code va dans la RAM cachee sous le KERNAL ($E000,
# voir ed.cfg) : ils n'appellent jamais le KERNAL. HIVAR : modules dont
# seules les variables y vont ; aucune n'est passee au KERNAL.
HIGH    = buf lay scr
HIVAR   =
LOW     = ed mnu kbd dlg fdl fio

OBJ     = $(addprefix obj/,$(addsuffix .o,$(LOW) $(HIVAR) $(HIGH))) obj/c64.o

all: ed.d64

obj:
	mkdir -p obj

$(addprefix obj/,$(addsuffix .o,$(LOW))): obj/%.o: src/%.c src/ed.h | obj
	$(CC65) $(CFLAGS) -o obj/$*.s $<
	$(CA65) -t c64 -o $@ obj/$*.s

$(addprefix obj/,$(addsuffix .o,$(HIGH))): obj/%.o: src/%.c src/ed.h | obj
	$(CC65) $(CFLAGS) --code-name HICODE --bss-name HIBSS -o obj/$*.s $<
	$(CA65) -t c64 -o $@ obj/$*.s

$(addprefix obj/,$(addsuffix .o,$(HIVAR))): obj/%.o: src/%.c src/ed.h | obj
	$(CC65) $(CFLAGS) --bss-name HIBSS -o obj/$*.s $<
	$(CA65) -t c64 -o $@ obj/$*.s

obj/c64.o: src/c64.s | obj
	$(CA65) -t c64 -o $@ $<

ed.prg: $(OBJ) ed.cfg
	$(LD65) -C ed.cfg -m ed.map -Ln ed.lbl -o $@ $(OBJ) c64.lib

ed.d64: ed.prg exemple.seq
	rm -f $@
	$(C1541) -format "ed c64,ed" d64 $@ \
	    -write ed.prg ed \
	    -write exemple.seq "lisez-moi,s" >/dev/null

run: ed.d64
	$(X64) -autostart ed.d64

clean:
	rm -rf obj ed.prg ed.d64 ed.map ed.lbl
