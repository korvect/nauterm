//! Geometry shared by rendering and pure model checks.
pub const SIDEBAR_WIDTH: f32 = 190.;
pub const COLLAPSED_SIDEBAR_WIDTH: f32 = 56.;
pub const DRAWER_WIDTH: f32 = 360.;
pub const CARD_GAP: f32 = 18.;
pub const CARD_MIN_WIDTH: f32 = 230.;
const CARD_FOUR_COLUMN_MIN_WIDTH: f32 = 260.;
const CARD_WIDE_MIN_WIDTH: f32 = 280.;
const COMPACT_GRID_COLUMN_LIMIT: usize = 3;
const CARD_MAX_WIDTH: f32 = 320.;

/// A connection can occupy a full tab, a drawer, or a short overview tile.
/// Bound the body from the actual container, keeping the footer out of its
/// scroll region. The normal-size reference spacing remains unchanged.
pub struct ConnectionMetrics {
    pub compact: bool,
    pub short: bool,
    pub top: f32,
    pub bottom: f32,
    pub horizontal: f32,
    pub inner: f32,
    pub progress_top: f32,
    pub progress_bottom: f32,
    pub footer_gap: f32,
    pub body_max: f32,
}
impl ConnectionMetrics {
    pub fn with_footer_height(mut self, height: f32) -> Self {
        let baseline = if self.compact { 24. } else { 36. };
        self.body_max = (self.body_max - (height - baseline).max(0.)).max(0.);
        self
    }
    pub fn new(height: f32, drawer: bool) -> Self {
        let short = height < 420.;
        let compact = drawer || short;
        let top = if short {
            16.
        } else {
            (24. + height - 420.).min(if drawer { 72. } else { 80. })
        };
        let bottom = if compact { 16. } else { 24. };
        let inner = if compact { 0. } else { 22. };
        let progress_top = if short { 12. } else { 22. };
        let progress_bottom = if short { 12. } else { 28. };
        let footer_gap = if short { 12. } else { 26. };
        let fixed = 40.
            + 36.
            + progress_top
            + progress_bottom
            + footer_gap
            + if compact { 24. } else { 36. };
        Self {
            compact,
            short,
            top,
            bottom,
            horizontal: if compact { 16. } else { 24. },
            inner,
            progress_top,
            progress_bottom,
            footer_gap,
            body_max: (height - top - bottom - fixed).max(0.),
        }
    }
}

/// Available width after reserving right drawers, before laying out the sidebar.
pub fn sidebar_can_expand(available: f32) -> bool {
    available >= 760.
}

pub fn sidebar_width(available: f32) -> f32 {
    if sidebar_can_expand(available) {
        SIDEBAR_WIDTH
    } else {
        COLLAPSED_SIDEBAR_WIDTH
    }
}

#[derive(Clone, Copy)]
pub struct CardGrid {
    pub columns: u16,
    pub max_width: Option<f32>,
}

impl CardGrid {
    pub fn new(content_width: f32, item_count: usize, list: bool) -> Self {
        if list {
            return Self {
                columns: 1,
                max_width: None,
            };
        }
        let column_limit = item_count.clamp(1, u16::MAX as usize);
        let width_with_gap = content_width.max(1.) + CARD_GAP;
        let compact_columns = ((width_with_gap / (CARD_MIN_WIDTH + CARD_GAP)).floor() as usize)
            .min(COMPACT_GRID_COLUMN_LIMIT);
        let compact_or_four_columns =
            if width_with_gap >= 4. * (CARD_FOUR_COLUMN_MIN_WIDTH + CARD_GAP) {
                4
            } else {
                compact_columns
            };
        let wide_columns = (width_with_gap / (CARD_WIDE_MIN_WIDTH + CARD_GAP)).floor() as usize;
        let columns = compact_or_four_columns
            .max(wide_columns)
            .clamp(1, column_limit) as u16;
        let gaps = f32::from(columns - 1) * CARD_GAP;
        let max_width = (usize::from(columns) == column_limit)
            .then_some(f32::from(columns) * CARD_MAX_WIDTH + gaps);
        Self { columns, max_width }
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn short_connection_tiles_reserve_space_for_logs_without_covering_the_footer() {
        let normal = super::ConnectionMetrics::new(716., false);
        assert!(!normal.compact);
        assert_eq!(
            (normal.top, normal.bottom, normal.horizontal, normal.inner),
            (80., 24., 24., 22.)
        );
        assert_eq!(
            (
                normal.progress_top,
                normal.progress_bottom,
                normal.footer_gap
            ),
            (22., 28., 26.)
        );
        for height in [280., 306., 396., 419.] {
            let tile = super::ConnectionMetrics::new(height, false);
            assert!(tile.compact);
            // One 18px error line and its gap leave a readable inner log area.
            assert!(tile.body_max - 18. - 16. >= 78.);
            let used = tile.top
                + tile.bottom
                + 40.
                + 36.
                + tile.progress_top
                + tile.progress_bottom
                + tile.body_max
                + tile.footer_gap
                + 24.;
            assert_eq!(used, height);
        }
        let at_threshold = super::ConnectionMetrics::new(420., false);
        assert!(!at_threshold.compact);
        assert_eq!(at_threshold.top, 24.);
        let drawer = super::ConnectionMetrics::new(600., true);
        assert!(drawer.compact);
        assert_eq!(drawer.top, 72.);
    }
    #[test]
    fn wrapped_connection_footer_reserves_an_extra_row_without_widening_the_drawer() {
        let normal = super::ConnectionMetrics::new(600., false);
        let wrapped = super::ConnectionMetrics::new(600., false).with_footer_height(80.);
        assert_eq!(wrapped.body_max, normal.body_max - 44.);
        let compact = super::ConnectionMetrics::new(320., true);
        assert_eq!(compact.horizontal, 16.);
        assert_eq!(
            super::ConnectionMetrics::new(320., true)
                .with_footer_height(56.)
                .body_max,
            compact.body_max - 32.
        );
        assert_eq!(
            super::ConnectionMetrics::new(320., true)
                .with_footer_height(1000.)
                .body_max,
            0.
        );
    }
    #[test]
    fn cards_reflow_with_drawer_and_grow_with_available_width() {
        use super::CardGrid;
        let wide = CardGrid::new(1000., 8, false);
        assert_eq!(wide.columns, 3);
        assert_eq!(CardGrid::new(478., 8, false).columns, 2);
        assert_eq!(CardGrid::new(200., 8, false).columns, 1);
        assert_eq!(CardGrid::new(478., 8, true).columns, 1);
        assert_eq!(CardGrid::new(1094., 8, false).columns, 4);
        assert_eq!(CardGrid::new(1472., 8, false).columns, 5);
        assert_eq!(CardGrid::new(1770., 20, false).columns, 6);
        assert_eq!(CardGrid::new(2068., 20, false).columns, 7);
        assert_eq!(CardGrid::new(4000., 20, false).columns, 13);
        assert_eq!(CardGrid::new(1600., 2, false).columns, 2);
        // Fractional window sizes must not let Flex wrap the third card onto
        // a new row: tracks, not a rounded per-card width, own placement.
        for step in 0..3680 {
            let width = 726. + step as f32 / 10.;
            assert_eq!(CardGrid::new(width, 8, false).columns, 3);
        }
        for width in [
            230., 477.9, 478., 725.9, 726., 1093.9, 1094., 1471.9, 1472., 1769.9, 1770., 4000.,
        ] {
            let grid = CardGrid::new(width, 30, false);
            let used = width.min(grid.max_width.unwrap_or(width));
            let card_width =
                (used - super::CARD_GAP * f32::from(grid.columns - 1)) / f32::from(grid.columns);
            let min_width = match grid.columns {
                1..=3 => super::CARD_MIN_WIDTH,
                4 => super::CARD_FOUR_COLUMN_MIN_WIDTH,
                _ => super::CARD_WIDE_MIN_WIDTH,
            };
            assert!(card_width >= min_width);
        }
        assert_eq!(super::sidebar_width(759.), 56.);
        assert_eq!(super::sidebar_width(760.), 190.);
        let expanded = 1920. - super::SIDEBAR_WIDTH - 52.;
        let collapsed = 1920. - super::COLLAPSED_SIDEBAR_WIDTH - 52.;
        assert_eq!(CardGrid::new(expanded, 8, false).columns, 5);
        assert_eq!(CardGrid::new(collapsed, 8, false).columns, 6);
    }

    #[test]
    fn cards_stretch_until_all_items_fit_on_a_single_row() {
        use super::CardGrid;
        assert_eq!(CardGrid::new(1000., 1, false).max_width, Some(320.));
        assert_eq!(CardGrid::new(1000., 2, false).max_width, Some(658.));
        assert_eq!(CardGrid::new(1000., 3, false).max_width, Some(996.));
        assert_eq!(CardGrid::new(1000., 1, true).max_width, None);

        for (width, columns) in [(477.5, 1), (478., 2), (725.5, 2), (726., 3)] {
            let grid = CardGrid::new(width, 4, false);
            assert_eq!(grid.columns, columns);
            assert_eq!(grid.max_width, None);
        }
        assert_eq!(CardGrid::new(726., 3, false).max_width, Some(996.));
    }
}
