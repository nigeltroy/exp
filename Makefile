.PHONY: generate lint test-core open

generate:
	xcodegen generate

lint:
	swiftlint lint --strict

test-core:
	swift test --package-path Packages/ExpCore

open: generate
	open Exp.xcodeproj
