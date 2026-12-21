.PHONY: package
package:
	mkdir -p dist
	git archive --format=zip --prefix=Fluxline/ -o dist/Fluxline.zip HEAD
