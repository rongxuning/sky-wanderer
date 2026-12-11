package sport

import (
	"encoding/json"
	"errors"
	"log"
	"os"
	"path/filepath"
)

func OpenFile(path string) (Store, error) {
	data, err := readSportFile(path)
	if err != nil {
		return nil, err
	}
	store := &memoryStore{data: data}
	store.onChange = func() {
		if err := writeSportFile(path, store.data); err != nil {
			log.Printf("sport store write: %v", err)
		}
	}
	return store, nil
}

func readSportFile(path string) (*memoryData, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return emptyMemory(), nil
		}
		return nil, err
	}
	parsed := emptyMemory()
	if len(raw) == 0 {
		return parsed, nil
	}
	if err := json.Unmarshal(raw, parsed); err != nil {
		return nil, err
	}
	if parsed.Requests == nil {
		parsed.Requests = []Request{}
	}
	if parsed.Friendships == nil {
		parsed.Friendships = []Friendship{}
	}
	if parsed.Sessions == nil {
		parsed.Sessions = []Session{}
	}
	if parsed.Members == nil {
		parsed.Members = []Member{}
	}
	if parsed.Presence == nil {
		parsed.Presence = []Presence{}
	}
	return parsed, nil
}

func writeSportFile(path string, data *memoryData) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(data, "", "  ")
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	return os.WriteFile(path, raw, 0o644)
}
