package handlers

import (
	"net/http"

	"github.com/TheTractorHacker/openfamily/backend/internal/circles"
)

// knownIDShape answers 404 "<what> not found" for an id that is not a UUID and
// so cannot exist; without it the database refuses the value and the caller
// sees a 500. An empty id is left to the handler's own message.
func knownIDShape(w http.ResponseWriter, id, what string) bool {
	if id == "" || circles.ValidID(id) {
		return true
	}
	writeError(w, http.StatusNotFound, what+" not found")
	return false
}
