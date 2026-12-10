package community

import "testing"

func TestPairOrdersIDs(t *testing.T) {
	a, b := Pair("m", "a")
	if a != "a" || b != "m" {
		t.Fatalf("%s %s", a, b)
	}
}