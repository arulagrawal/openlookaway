APP := OpenLookAway.app

.PHONY: build install
build:
	scripts/build.sh

# Replace the copy in /Applications and relaunch it.
install: build
	pkill -x OpenLookAway || true
	rm -rf /Applications/$(APP)
	ditto dist/$(APP) /Applications/$(APP)
	open /Applications/$(APP)
