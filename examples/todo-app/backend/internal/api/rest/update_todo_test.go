package rest

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/daax-dev/nanofuse/examples/todo-app/backend/internal/domain"
	"github.com/daax-dev/nanofuse/examples/todo-app/backend/internal/observability"
	"github.com/daax-dev/nanofuse/examples/todo-app/backend/internal/storage"
)

func send(t *testing.T, server http.Handler, method, path, body string, wantStatus int) domain.Todo {
	t.Helper()
	response := httptest.NewRecorder()
	server.ServeHTTP(response, httptest.NewRequest(method, path, strings.NewReader(body)))
	if response.Code != wantStatus {
		t.Fatalf("%s %s %s: got status %d, want %d: %s", method, path, body, response.Code, wantStatus, response.Body)
	}
	var todo domain.Todo
	if err := json.Unmarshal(response.Body.Bytes(), &todo); err != nil {
		t.Fatal(err)
	}
	return todo
}

func TestUpdateTodo(t *testing.T) {
	if err := observability.InitLogger(false); err != nil {
		t.Fatal(err)
	}
	repo, err := storage.NewDuckDBRepository(filepath.Join(t.TempDir(), "todos.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer repo.Close()
	server := NewServer(domain.NewTodoService(repo), "")

	for _, test := range []struct {
		body  string
		apply func(*domain.Todo)
	}{
		{`{"title":"new"}`, func(todo *domain.Todo) { todo.Title = "new" }},
		{`{"description":"new"}`, func(todo *domain.Todo) { todo.Description = "new" }},
		{`{"completed":true}`, func(todo *domain.Todo) { todo.Completed = true }},
		{`{"priority":5}`, func(todo *domain.Todo) { todo.Priority = 5 }},
		{`{"tags":["b","c"]}`, func(todo *domain.Todo) { todo.Tags = []string{"b", "c"} }},
	} {
		t.Run(test.body, func(t *testing.T) {
			created := send(t, server, "POST", "/api/v1/todos", `{"title":"old","priority":1,"tags":["a"]}`, http.StatusCreated)
			path := "/api/v1/todos/" + created.ID.String()
			want := send(t, server, "GET", path, "", http.StatusOK)
			test.apply(&want)

			updated := send(t, server, "PUT", path, test.body, http.StatusOK)
			if !updated.UpdatedAt.After(want.UpdatedAt) {
				t.Errorf("updated_at did not advance: %v, then %v", want.UpdatedAt, updated.UpdatedAt)
			}
			want.UpdatedAt = updated.UpdatedAt
			if !reflect.DeepEqual(updated, want) {
				t.Errorf("PUT returned %+v, want %+v", updated, want)
			}
			if stored := send(t, server, "GET", path, "", http.StatusOK); !reflect.DeepEqual(stored, want) {
				t.Errorf("GET returned %+v, want %+v", stored, want)
			}
		})
	}
}
