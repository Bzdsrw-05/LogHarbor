///|
// Integer Maidenhead cell boundaries in sixth-character subsquare units.
// The longitude axis wraps from the last cell back to the first.
priv struct GridCell {
  x : Int32
  y : Int32
  size : Int32
}

///|
const LONGITUDE_CELLS : Int32 = 18 * 10 * 24

///|
fn grid_cell(locator : String) -> GridCell? {
  guard (locator.length() == 4 || locator.length() == 6) &&
    valid_square(locator) else {
    return None
  }
  let chars = @model.canonical_name(locator).to_array()
  let field_x = chars[0].to_int() - 'A'.to_int()
  let field_y = chars[1].to_int() - 'A'.to_int()
  let square_x = chars[2].to_int() - '0'.to_int()
  let square_y = chars[3].to_int() - '0'.to_int()
  let x = (field_x * 10 + square_x) * 24
  let y = (field_y * 10 + square_y) * 24
  if chars.length() == 4 {
    Some({ x, y, size: 24, })
  } else {
    Some({
      x: x + chars[4].to_int() - 'A'.to_int(),
      y: y + chars[5].to_int() - 'A'.to_int(),
      size: 1,
    })
  }
}

///|
fn intervals_overlap(
  start_a : Int32,
  end_a : Int32,
  start_b : Int32,
  end_b : Int32,
) -> Bool {
  start_a < end_b && start_b < end_a
}

///|
fn cells_share_edge(a : GridCell, b : GridCell) -> Bool {
  let x_touch = (a.x + a.size) % LONGITUDE_CELLS == b.x ||
    (b.x + b.size) % LONGITUDE_CELLS == a.x
  let y_touch = a.y + a.size == b.y || b.y + b.size == a.y
  (x_touch && intervals_overlap(a.y, a.y + a.size, b.y, b.y + b.size)) ||
  (y_touch && intervals_overlap(a.x, a.x + a.size, b.x, b.x + b.size))
}

///|
fn corner_quadrant(cell : GridCell, x : Int32, y : Int32) -> Int32? {
  let east = cell.x == x
  let west = (cell.x + cell.size) % LONGITUDE_CELLS == x
  let north = cell.y == y
  let south = cell.y + cell.size == y
  if east && north {
    Some(0)
  } else if west && north {
    Some(1)
  } else if east && south {
    Some(2)
  } else if west && south {
    Some(3)
  } else {
    None
  }
}

///|
fn quadrants_at(cells : Array[GridCell], x : Int32, y : Int32) -> Int32 {
  let quadrants : Set[Int32] = Set([])
  for cell in cells {
    if corner_quadrant(cell, x, y) is Some(quadrant) {
      quadrants.add(quadrant)
    }
  }
  quadrants.length()
}

///|
fn valid_vucc(squares : Array[String]) -> Bool {
  guard squares.length() == 2 || squares.length() == 4 else { return false }
  let precision = squares[0].length()
  guard squares.all(fn(square) { square.length() == precision }) else {
    return false
  }
  let cells : Array[GridCell] = []
  for square in squares {
    guard grid_cell(square) is Some(cell) else { return false }
    cells.push(cell)
  }
  match cells {
    [a, b] => cells_share_edge(a, b)
    [a, _, _, _] => {
      let right = (a.x + a.size) % LONGITUDE_CELLS
      let top = a.y + a.size
      quadrants_at(cells, a.x, a.y) == 4 ||
      quadrants_at(cells, a.x, top) == 4 ||
      quadrants_at(cells, right, a.y) == 4 ||
      quadrants_at(cells, right, top) == 4
    }
    _ => false
  }
}

///|
fn locator_matches_set(locator : String, squares : Array[String]) -> Bool {
  let key = @model.canonical_name(locator)
  squares.any(fn(square) {
    let square = @model.canonical_name(square)
    key.has_prefix(square) || square.has_prefix(key)
  })
}
