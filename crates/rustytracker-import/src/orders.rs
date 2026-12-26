//! The list of patterns to play, which has markers in both formats.

use rustytracker_core::MAX_ACTIVE_ORDERS;

const ORDER_MARKER: u8 = 254;
const ORDER_END: u8 = 255;

/// The orders without markers, and where each one in the file went.
pub(crate) fn playable_orders(file: &[u8], pattern_count: usize) -> (Vec<u8>, Vec<u8>) {
    let mut orders = Vec::new();
    let mut map = Vec::new();
    for &order in file {
        if order == ORDER_END || orders.len() == MAX_ACTIVE_ORDERS {
            break;
        }
        map.push(orders.len() as u8);
        if order != ORDER_MARKER && usize::from(order) < pattern_count {
            orders.push(order);
        }
    }
    // A jump to a marker at the end starts over.
    for target in &mut map {
        if usize::from(*target) >= orders.len() {
            *target = 0;
        }
    }
    if orders.is_empty() {
        orders.push(0);
    }
    (orders, map)
}
