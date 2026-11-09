package leita_licence

import "core:time"

// ACTIVATE_URL exchanges a receipt key for a signed licence line.
ACTIVATE_URL :: "https://mordaunt.dev/leita/activate"

// ACTIVATE_ENV replaces the whole activation URL, including its path.
ACTIVATE_ENV :: "LEITA_ACTIVATE_URL"

// ACTIVATE_TIMEOUT bounds a receipt key exchange.
ACTIVATE_TIMEOUT :: 30 * time.Second
