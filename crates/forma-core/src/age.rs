//! Age ratings as Forma keeps them (`ESRB:E,PEGI:7`, see [`crate::field::AGE_RATING`]): whether
//! they make a game one for children.

/// Each board's ratings for ages up to 10, short forms as kept. A rating not listed (`T`, `12`,
/// one not known) is older.
const UP_TO_TEN: &[(&str, &[&str])] = &[
    ("ESRB", &["EC", "E", "E10+", "KA", "K-A"]),
    ("PEGI", &["3", "4", "6", "7"]),
    ("CERO", &["A", "FREE"]),
    ("USK", &["0", "6"]),
    ("ACB", &["G", "PG"]),
    ("GRAC", &["ALL"]),
    ("CLASSIND", &["L", "10"]),
    ("BBFC", &["U", "PG"]),
];

/// For children: at least one rating, and every one of them for ages up to 10. A rating from a
/// board not known, or one not understood, counts against it.
pub fn for_children(ratings: &str) -> bool {
    let mut any = false;
    for pair in ratings.split(',') {
        let Some((board, rating)) = pair.split_once(':') else {
            return false;
        };
        let (board, rating) = (
            board.trim().to_ascii_uppercase(),
            rating.trim().to_ascii_uppercase(),
        );
        let young = UP_TO_TEN
            .iter()
            .any(|(b, ok)| *b == board && ok.contains(&rating.as_str()));
        if !young {
            return false;
        }
        any = true;
    }
    any
}

#[cfg(test)]
mod tests {
    use super::for_children;

    #[test]
    fn games_rated_up_to_ten_by_every_board_are_for_children() {
        assert!(for_children("ESRB:E"));
        assert!(for_children("ESRB:E10+,PEGI:7"));
        assert!(for_children("PEGI:3,USK:0,CERO:A"));
        assert!(for_children("ESRB:KA,CERO:FREE"));
        assert!(!for_children("ESRB:E,PEGI:12"));
        assert!(!for_children("ESRB:T"));
        assert!(!for_children("ESRB:M,PEGI:18"));
        assert!(!for_children("XYZ:E"));
        assert!(!for_children(""));
        assert!(!for_children("E"));
    }
}
