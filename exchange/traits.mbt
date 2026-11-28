///|
pub extend TextPolicy with Eq::{equal, not_equal}

///|
pub extend TextPolicy with @debug.Debug::{to_repr}

///|
pub extend ChangeKind with Eq::{equal, not_equal}

///|
pub extend ChangeKind with @debug.Debug::{to_repr}

///|
pub extend Change with @debug.Debug::{to_repr}

///|
pub extend Projection with @debug.Debug::{to_repr}

///|
pub extend ProjectionError with @debug.Debug::{to_repr}
