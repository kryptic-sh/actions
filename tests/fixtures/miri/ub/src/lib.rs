pub fn third(values: &[u8]) -> u8 {
    let ptr = values.as_ptr();
    // Undefined behaviour on purpose: a slice shorter than three is read past
    // its end. Native test runs usually read whatever is there and pass.
    unsafe { *ptr.add(2) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_inside_the_slice() {
        assert_eq!(third(&[1, 2, 3]), 3);
    }

    #[test]
    fn reads_past_the_slice() {
        let heap = vec![1u8, 2].into_boxed_slice();
        let _ = third(&heap);
    }
}
