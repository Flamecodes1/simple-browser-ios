//! Converts the Adblock Plus filter lists in `Blocklists/` into Safari content-blocker JSON
//! (WKContentRuleList), the same way Brave does for iOS (adblock-rust `content-blocking`).
//! Usage: cargo run --release -- <Blocklists dir> <output dir>
use adblock::lists::{FilterSet, ParseOptions, RuleTypes};

/// WebKit refuses lists above 150 000 rules; stay well below per file.
const CHUNK: usize = 40_000;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let (src, out) = (&args[1], &args[2]);
    let mut set = FilterSet::new(true);
    for name in ["easylist.txt", "easyprivacy.txt", "simple-extra.txt"] {
        let text = std::fs::read_to_string(format!("{src}/{name}")).expect(name);
        set.add_filter_list(text, ParseOptions { rule_types: RuleTypes::All, ..Default::default() });
    }
    let (rules, used) = set.into_content_blocking().expect("content blocking conversion");
    println!("{} filters -> {} rules", used.len(), rules.len());
    // WebKit's rule compiler rejects a whole list for one bad rule: keep only what it accepts.
    let mut rules: Vec<serde_json::Value> = rules
        .into_iter()
        .map(|r| serde_json::to_value(r).expect("rule as JSON"))
        .map(separator_class)
        .filter(webkit_ok)
        .map(sorted_trigger)
        .collect();
    // adblock-rust hands them out in a new order every time. Their order means nothing (the
    // exceptions come last anyway), and the same lists must give the same files.
    rules.sort_by_cached_key(|r| r.to_string());
    println!("{} rules WebKit can compile", rules.len());
    let _ = std::fs::create_dir_all(out);
    // Exceptions only cancel rules of their own list, so every file ends with all of them.
    let (allow, rest): (Vec<_>, Vec<_>) =
        rules.into_iter().partition(|r| r["action"]["type"] == "ignore-previous-rules");
    let mut prints = serde_json::Map::new();
    for (i, chunk) in rest.chunks(CHUNK).enumerate() {
        let name = format!("blocklist-{i}.json");
        let list: Vec<&serde_json::Value> = chunk.iter().chain(allow.iter()).collect();
        let text = serde_json::to_string(&list).unwrap();
        std::fs::write(format!("{out}/{name}"), &text).unwrap();
        println!("{name}: {} rules", list.len());
        prints.insert(name, fingerprint(text.as_bytes()).into());
    }
    // The app compiles a list again only when its fingerprint changed.
    std::fs::write(format!("{out}/fingerprints.json"), serde_json::Value::Object(prints).to_string()).unwrap();
}

/// FNV-1a, 64 bit: the same for the same rules on every machine.
fn fingerprint(bytes: &[u8]) -> String {
    let h = bytes.iter().fold(0xcbf2_9ce4_8422_2325_u64, |h, b| (h ^ u64::from(*b)).wrapping_mul(0x0100_0000_01b3));
    format!("{h:016x}")
}

/// A few filters keep the ABP separator `^` escaped (`\^`), which would only match a literal
/// caret. Turn it into what it means: one separator character (after a host: `/`, `:`, `?`).
fn separator_class(mut rule: serde_json::Value) -> serde_json::Value {
    if let Some(f) = rule["trigger"]["url-filter"].as_str() {
        if f.contains("\\^") {
            let fixed = f.replace("\\^", "[/:?=&]");
            rule["trigger"]["url-filter"] = serde_json::Value::String(fixed);
        }
    }
    rule
}

/// Domains and resource types in a fixed order.
fn sorted_trigger(mut rule: serde_json::Value) -> serde_json::Value {
    if let Some(trigger) = rule["trigger"].as_object_mut() {
        for list in trigger.values_mut().filter_map(|v| v.as_array_mut()) {
            list.sort_by(|a, b| a.as_str().cmp(&b.as_str()));
        }
    }
    rule
}

/// url-filter supports only a small regex subset (no `|`, `{n}`, `\d`, `\b`, …), ASCII only;
/// domains must be lowercase ASCII.
fn webkit_ok(rule: &serde_json::Value) -> bool {
    let trigger = &rule["trigger"];
    let Some(filter) = trigger["url-filter"].as_str() else { return false };
    if !filter.is_ascii() || filter.contains('|') || filter.contains('{') {
        return false;
    }
    let mut chars = filter.chars();
    while let Some(c) = chars.next() {
        if c == '\\' {
            match chars.next() {
                Some(n) if n.is_ascii_alphanumeric() => return false,
                None => return false,
                _ => {}
            }
        }
    }
    for key in ["if-domain", "unless-domain"] {
        if let Some(list) = trigger[key].as_array() {
            if list.is_empty() {
                return false;
            }
            for d in list {
                match d.as_str() {
                    Some(d) if d.is_ascii() && d == d.to_ascii_lowercase() => {}
                    _ => return false,
                }
            }
        }
    }
    true
}
