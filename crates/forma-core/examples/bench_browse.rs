//! Times what the UI asks while browsing, against a real library file.
//!
//! cargo run --release -p forma-core --example bench_browse -- <library.db> [view]
//!
//! Opens every view's top level, then each of its groups' first page as a theme does
//! (300 games around the selection), and the groups under those, and prints the slowest calls.

use std::time::Instant;

use forma_core::hierarchy::{Listing, Page, load_views};
use forma_core::{Library, Paths};

fn main() {
    let mut args = std::env::args().skip(1);
    let file = args.next().expect("the library.db to read");
    let only = args.next();
    let paths = Paths::resolve(|_| None);
    let catalog = load_views(&paths);
    let t = Instant::now();
    let lib = Library::open(std::path::Path::new(&file)).expect("library");
    println!("open: {} ms", t.elapsed().as_millis());

    let mut times: Vec<(u128, String)> = Vec::new();
    for entry in &catalog.views {
        let view = &entry.view;
        if only.as_deref().is_some_and(|v| v != view.id) {
            continue;
        }
        let t = Instant::now();
        let Ok(top) = lib.browse(view, &[], Page::default()) else {
            continue;
        };
        times.push((t.elapsed().as_micros(), format!("{} /", view.id)));
        let keys: Vec<String> = match &top.listing {
            Listing::Groups { items, .. } => items.iter().map(|g| g.key.clone()).collect(),
            Listing::Branches { items } => items.iter().map(|b| b.id.clone()).collect(),
            Listing::Games { .. } => Vec::new(),
        };
        for key in keys {
            let page = Page {
                offset: 0,
                limit: 300,
            };
            let t = Instant::now();
            let got = lib.browse(view, std::slice::from_ref(&key), page);
            times.push((
                t.elapsed().as_micros(),
                format!(
                    "{} /{key}{}",
                    view.id,
                    if got.is_ok() { "" } else { " (error)" }
                ),
            ));
            // A level of groups under it (a kind's systems): each one's first page too.
            let Ok(Listing::Groups { items, .. }) = got.map(|p| p.listing) else {
                continue;
            };
            for group in items {
                let path = [key.clone(), group.key.clone()];
                let t = Instant::now();
                let ok = lib.browse(view, &path, page).is_ok();
                times.push((
                    t.elapsed().as_micros(),
                    format!(
                        "{} /{key}/{}{}",
                        view.id,
                        group.key,
                        if ok { "" } else { " (error)" }
                    ),
                ));
            }
        }
    }
    let total: u128 = times.iter().map(|(us, _)| us).sum();
    times.sort_by_key(|t| std::cmp::Reverse(t.0));
    println!(
        "{} calls, {} ms in all; slowest:",
        times.len(),
        total / 1000
    );
    for (us, what) in times.iter().take(15) {
        println!("{:>8.1} ms  {what}", *us as f64 / 1000.0);
    }
}
