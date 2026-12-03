PYTHON ?= python3

.PHONY: gen-unicode
gen-unicode:
	$(PYTHON) scripts/gen_unicode.py src/qasm3/unicode.mbt
