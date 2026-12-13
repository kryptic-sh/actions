pub fn third(values: &[u8]) -> Option<u8> {
    let ptr = values.as_ptr();
    // SAFETY: the index is checked against the slice's length first.
    (values.len() > 2).then(|| unsafe { *ptr.add(2) })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_inside_the_slice() {
        assert_eq!(third(&[1, 2, 3]), Some(3));
        assert_eq!(third(&[1, 2]), None);
    }
}
