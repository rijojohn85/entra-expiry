.PHONY: check fmt vet lint test

# Runs the same checks as .github/workflows/ci.yml (the `test` job).
check: fmt vet lint test

fmt:
	@test -z "$$(gofmt -l .)" || { echo "gofmt needed on:"; gofmt -l .; exit 1; }

vet:
	go vet ./...

lint:
	golangci-lint run

test:
	go test -race ./... -count=1
