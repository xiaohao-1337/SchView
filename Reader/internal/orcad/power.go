package orcad

import "strings"

// POWER_PINS declares physical, implicit supply pins. Placed pins keep their
// explicit wiring or NC marker. Capture's POWER_GROUP assignments rename rails.
func powerAssignments(properties map[string]string) (map[string]string, bool) {
	renames := map[string]string{}
	ok := true
	for _, assignment := range strings.Split(properties["POWER_GROUP"], ";") {
		if strings.TrimSpace(assignment) == "" {
			continue
		}
		a, b, found := strings.Cut(assignment, "=")
		a, b = strings.TrimSpace(a), strings.TrimSpace(b)
		if !found || a == "" || b == "" {
			ok = false
			continue
		}
		renames[strings.ToUpper(a)] = b
	}
	pins := map[string]string{}
	for _, group := range strings.Split(properties["POWER_PINS"], ";") {
		group = strings.Trim(strings.TrimSpace(group), "()")
		if group == "" {
			continue
		}
		name, numbers, found := strings.Cut(group, ":")
		name = strings.TrimSpace(name)
		if !found || name == "" {
			ok = false
			continue
		}
		if override := renames[strings.ToUpper(name)]; override != "" {
			name = override
		}
		for _, n := range strings.Split(numbers, ",") {
			n = strings.TrimSpace(n)
			if n == "" {
				ok = false
				continue
			}
			if old, exists := pins[n]; exists && old != name {
				ok = false
			}
			pins[n] = name
		}
	}
	return pins, ok
}
