// Circle Wrap — annotated Processing sketch
// Drag the numbered circles, scroll to resize, and use Ctrl+F to flip a circle between inside and outside.
// Ctrl+D removes the selection. The sidebar can also select a circle that is hard to reach on the canvas.
// The rendered loop is a closed sequence of circular contact arcs joined by common tangents.
// Inside circles support the enclosing loop. Outside circles can push the loop inward at a contact edge.
import java.awt.Dimension;
import java.awt.EventQueue;
import java.awt.Frame;
import java.awt.BasicStroke;
import java.awt.Color;
import java.awt.Graphics2D;
import java.awt.geom.Area;
import java.awt.geom.Line2D;
import java.awt.geom.Path2D;
import java.awt.geom.PathIterator;
import java.util.Arrays;
import java.util.Collections;
import processing.event.KeyEvent;
import processing.awt.PSurfaceAWT;
import processing.event.MouseEvent;

// The sidebar uses fixed logical-pixel dimensions. The rest of the resizable window is the geometry canvas.
final int PANEL_WIDTH = 242;
final int PANEL_PADDING = 24;
final int ADD_TOP = 123;
final int ADD_HEIGHT = 38;
final int FIRST_ROW_TOP = 174;
final int ROW_HEIGHT = 48;
// These bounds apply to UI edits. Circle centers and radii are stored in canvas coordinates.
final int MIN_CIRCLES = 1;
final int MAX_CIRCLES = 10;
final int MIN_RADIUS = 18;
final int MAX_RADIUS = 150;
final int RADIUS_STEP = 5;
final double FULL_TURN = 2.0 * Math.PI;
// Allow a fraction of a pixel at approximate arc contacts. The polygon sampling error is smaller than this allowance.
final double CONTACT_TOLERANCE = 0.25d;
final double OUTLINE_FLATNESS = 0.025d;

final int INK = #203139;
final int MUTED = #526773;
final int LOOP_COLOR = #173E50;
final Color BAND_COLOR = new Color(LOOP_COLOR, true);
final BasicStroke BAND_STROKE = new BasicStroke(3, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND);

final int[] CIRCLE_COLORS = {#1B796C, #945326, #5F5599, #326895, #9A4562};

// The list order controls numbering and is the initial order for resolving outside contacts.
// Edge locks refer to Circle objects, so removing or renumbering a row does not change unrelated locks.
ArrayList<Circle> circles = new ArrayList<Circle>(Arrays.asList(
  new Circle(224, 234, 68, #1B796C),
  new Circle(480, 232, 94, #945326),
  new Circle(341, 414, 54, #5F5599)
));
int firstVisibleCircle = 0;
int nextColor = 3;

// A click updates selection. A drag also keeps the initial pointer offset, which prevents the center jumping to the cursor.
int draggedCircle = -1;
int selectedCircle = -1;
float dragOffsetX, dragOffsetY;

// Window and display

// Java2D gives the sketch a native resizable AWT window and lets it draw the same path that the solver validates.
void settings() {
  size(942, 600, JAVA2D);
  smooth(4);
}

// Configure the native window on the AWT event thread. Translate the initial layout to the current canvas center.
void setup() {
  surface.setTitle("Circle Wrap");
  surface.setResizable(true);
  PSurfaceAWT.SmoothCanvas canvas = (PSurfaceAWT.SmoothCanvas) surface.getNative();
  Frame frame = canvas.getFrame();
  EventQueue.invokeLater(() -> {
    frame.setMinimumSize(new Dimension(620, 400));
    frame.setExtendedState(frame.getExtendedState() | Frame.MAXIMIZED_BOTH);
  });
  textFont(createFont("SansSerif", 14, true));
  float offsetX = (canvasWidth() - 700) / 2.0;
  float offsetY = (height - 600) / 2.0;
  for (Circle circle : circles) {
    circle.x += offsetX;
    circle.y += offsetY;
  }
}

// Use the drawing area only when placing circles and converting the sidebar's mouse coordinates.
int canvasWidth() {
  return width - PANEL_WIDTH;
}

// Clamp centers when there is room, draw the canvas under a clip, and draw the selected handle last.
// The sidebar is drawn after removing the canvas clip.
void draw() {
  keepCentersOnCanvas();
  background(#F7F8F5);
  clip(0, 0, canvasWidth(), height);
  drawGrid();

  for (Circle circle : circles) {
    stroke(circle.tint);
    strokeWeight(1.25);
    fill(circle.tint, 38);
    circle(circle.x, circle.y, 2 * circle.radius);
  }
  drawLoop();

  for (int i = 0; i < circles.size(); i++) {
    if (i != selectedCircle) {
      drawCenter(i);
    }
  }
  if (selectedCircle >= 0) {
    drawCenter(selectedCircle);
  }
  noClip();
  drawPanel();
}

// When the window gets smaller, attempt to keep inside centers reachable without moving a circle into a neighbor.
// Outside circles can sit beyond the viewport after a flip and remain selectable from the sidebar.
void keepCentersOnCanvas() {
  for (Circle circle : circles) {
    if (!circle.outside) {
      float x = constrain(circle.x, 16, canvasWidth() - 16);
      float y = constrain(circle.y, 16, height - 16);
      if (fitsCircle(circle, x, y, circle.radius)) {
        circle.x = x;
        circle.y = y;
      }
    }
  }
}

// The dot grid is a visual reference in canvas coordinates. Its spacing does not affect the solver.
void drawGrid() {
  stroke(#DCE4DF);
  strokeWeight(2);
  for (int x = 20; x < canvasWidth(); x += 24) {
    for (int y = 20; y < height; y += 24) {
      point(x, y);
    }
  }
}

// The ring identifies the selected circle. This handle is independent of the circle's physical radius.
void drawCenter(int index) {
  Circle circle = circles.get(index);
  if (index == selectedCircle) {
    noFill();
    stroke(circle.tint);
    strokeWeight(1.5);
    circle(circle.x, circle.y, 32);
  }

  noStroke();
  fill(circle.tint);
  circle(circle.x, circle.y, 24);
  fill(255);
  textAlign(CENTER, CENTER);
  textSize(13);
  text(index + 1, circle.x, circle.y - 1);
}

// The list is paged by available vertical space. Each row shows the live radius and the outside role when applicable.
void drawPanel() {
  int panelX = canvasWidth();
  int textX = panelX + PANEL_PADDING;
  noStroke();
  fill(#FFFFFF);
  rect(panelX, 0, PANEL_WIDTH, height);
  stroke(#DDE5E2);
  strokeWeight(1);
  line(panelX, 0, panelX, height);

  textAlign(LEFT, BASELINE);
  fill(INK);
  textSize(28);
  text("Circle Wrap", textX, 57);
  fill(MUTED);
  textSize(13);
  text("Click or drag to select.", textX, 85);
  text("Wheel resizes. Ctrl+F flips.", textX, 105);

  boolean canAdd = circles.size() < MAX_CIRCLES;
  String addLabel = canAdd ? "Add circle" : "10-circle limit reached";
  drawButton(addLabel, textX, ADD_TOP, PANEL_WIDTH - 2 * PANEL_PADDING, ADD_HEIGHT, canAdd);

  firstVisibleCircle = min(firstVisibleCircle, lastPageStart());
  int end = min(circles.size(), firstVisibleCircle + visibleRows());
  for (int i = firstVisibleCircle; i < end; i++) {
    drawRadiusRow(i, textX);
  }

  if (circles.size() > visibleRows()) {
    drawButton("Previous", textX, height - 62, 92, 30, true);
    drawButton("Next", textX + 102, height - 62, 92, 30, true);
  }

  fill(MUTED);
  textSize(13);
  String deleteHint = circles.size() > MIN_CIRCLES
    ? "Ctrl+D deletes the selection."
    : "At least one circle is required.";
  text(deleteHint, textX, height - 12);
}

// Use the same rounded treatment and alignment for add and paging controls.
void drawButton(String label, int x, int y, int w, int h, boolean enabled) {
  noStroke();
  fill(enabled ? LOOP_COLOR : MUTED);
  rect(x, y, w, h, 6);
  fill(255);
  textAlign(CENTER, CENTER);
  textSize(14);
  text(label, x + w / 2.0, y + h / 2.0 - 1);
  textAlign(LEFT, BASELINE);
}

// Leave room for controls below the rows, and keep at least one row reachable.
int visibleRows() {
  return max(1, (height - 70 - FIRST_ROW_TOP) / ROW_HEIGHT);
}

// Start the last page at a whole-page boundary, even if it has fewer rows.
int lastPageStart() {
  int rows = visibleRows();
  return ((circles.size() - 1) / rows) * rows;
}

// Selecting from the canvas also reveals that circle's sidebar page.
void selectCircle(int index) {
  selectedCircle = index;
  if (index >= 0) {
    firstVisibleCircle = (index / visibleRows()) * visibleRows();
  }
}

// Convert the model index to a visible row. The highlight follows the selection regardless of page.
void drawRadiusRow(int index, int textX) {
  Circle circle = circles.get(index);
  int y = rowTop(index - firstVisibleCircle);
  if (index == selectedCircle) {
    noStroke();
    fill(circle.tint, 24);
    rect(textX - 8, y, PANEL_WIDTH - 2 * PANEL_PADDING + 16, ROW_HEIGHT, 8);
  }

  int baseline = y + 29;
  textAlign(LEFT, BASELINE);
  textSize(14);
  fill(circle.tint);
  text("Circle " + (index + 1), textX, baseline);
  fill(MUTED);
  textAlign(RIGHT, BASELINE);
  text((circle.outside ? "Outside  " : "") + circle.radius + " px", width - PANEL_PADDING, baseline);
  textAlign(LEFT, BASELINE);
}

int rowTop(int index) {
  return FIRST_ROW_TOP + index * ROW_HEIGHT;
}

// Band construction and validation

// Draw the cached Bézier path with a local Graphics2D copy so style changes do not leak into Processing.
void drawLoop() {
  wrappedArcs();

  Graphics2D graphics = (Graphics2D) ((processing.awt.PGraphicsJava2D) g).g2.create();
  try {
    graphics.setColor(BAND_COLOR);
    graphics.setStroke(BAND_STROKE);
    graphics.draw(cachedBand.outline().path);
  } finally {
    graphics.dispose();
  }
}

// Start with the convex hull of inside disks, then insert outside contacts until no further circle can be attached.
// Postpone a circle whose previous branch depends on an outside circle that has yet to be placed.
// Try unresolved dependencies once when progress stalls, since an old supporting contact can have lifted off.
ArrayList<BeltArc> wrappedArcs() {
  if (cachedBand != null && cachedBand.matches()) {
    return cachedBand.arcs;
  }
  ArrayList<BeltArc> arcs = hullArcs();
  ArrayList<Circle> pending = new ArrayList<Circle>();
  for (Circle circle : circles) {
    if (circle.outside) {
      pending.add(circle);
    }
  }
  boolean addedContact = true;
  while (addedContact && !pending.isEmpty()) {
    addedContact = false;
    for (int i = 0; i < pending.size(); i++) {
      Circle circle = pending.get(i);
      if (pending.contains(circle.branchFrom) || pending.contains(circle.branchTo)) {
        continue;
      }
      ArrayList<BeltArc> pressed = pressBand(arcs, circle);
      if (pressed != arcs) {
        arcs = pressed;
        pending.remove(i--);
        addedContact = true;
      }
    }
  }
  for (Circle circle : pending) {
    if (pending.contains(circle.branchFrom) || pending.contains(circle.branchTo)) {
      arcs = pressBand(arcs, circle);
    }
  }
  cachedBand = new BandCache(arcs);
  return arcs;
}

BandCache cachedBand;

// Cache the accepted sequence and its drawing path. Positions, radii, roles, order, and locks all affect validity.
// Record the state after solving because contact resolution itself can update edge locks.
class BandCache {
  final ArrayList<BeltArc> arcs;
  BandOutline boundary;
  final Circle[] owners = circles.toArray(new Circle[0]);
  final float[] geometry = new float[4 * owners.length];
  final EdgeLocks locks = new EdgeLocks();

  BandCache(ArrayList<BeltArc> arcs) {
    this.arcs = arcs;
    for (int i = 0; i < owners.length; i++) {
      Circle circle = owners[i];
      int offset = 4 * i;
      geometry[offset] = circle.x;
      geometry[offset + 1] = circle.y;
      geometry[offset + 2] = circle.radius;
      geometry[offset + 3] = circle.outside ? 1 : 0;
    }
  }

  // Create the path only when drawing or a clearance check actually asks for it.
  BandOutline outline() {
    if (boundary == null) {
      boundary = new BandOutline(traceBand(arcs));
    }
    return boundary;
  }

  // Check object identity and all relevant mutable state before reusing a route.
  boolean matches() {
    if (circles.size() != owners.length) {
      return false;
    }
    for (int i = 0; i < owners.length; i++) {
      Circle circle = circles.get(i);
      int offset = 4 * i;
      Circle[] edge = locks.anchors[i];
      if (circle != owners[i] || circle.x != geometry[offset] || circle.y != geometry[offset + 1]
        || circle.radius != geometry[offset + 2] || (circle.outside ? 1 : 0) != geometry[offset + 3]
        || circle.edgeFrom != edge[0] || circle.edgeTo != edge[1]
        || circle.branchFrom != edge[2] || circle.branchTo != edge[3]) {
        return false;
      }
    }
    return true;
  }
}

// The unindented hull is also used to choose the exit direction when flipping an inside circle outward.
Path2D.Double buildHull() {
  return traceBand(hullArcs());
}

// Each arc starts at its first contact point. Connecting successive endpoints produces the straight tangents.
// Closing the path adds the final tangent back to the first arc.
Path2D.Double traceBand(ArrayList<BeltArc> arcs) {
  Path2D.Double path = new Path2D.Double();
  for (BeltArc arc : arcs) {
    appendArc(path, arc.circle, arc.start, arc.end);
  }
  path.closePath();
  return path;
}

// Sweep the direction of an outward normal through one turn.
// Between two candidate angles, the circle with the largest support value owns the hull arc.
// Merge the start and end arcs if the direction sweep happened to split a single circle at zero.
ArrayList<BeltArc> hullArcs() {
  ArrayList<Double> angles = tangentAngles();
  ArrayList<BeltArc> arcs = new ArrayList<BeltArc>();

  double arcStart = 0;
  Circle owner = outermostCircle((angles.get(0) + angles.get(1)) / 2);
  for (int i = 1; i < angles.size() - 1; i++) {
    double angle = angles.get(i);
    double nextAngle = angles.get(i + 1);
    if (nextAngle <= angle) {
      continue;
    }

    Circle nextOwner = outermostCircle((angle + nextAngle) / 2);
    if (nextOwner != owner) {
      arcs.add(new BeltArc(owner, arcStart, angle));
      arcStart = angle;
      owner = nextOwner;
    }
  }
  arcs.add(new BeltArc(owner, arcStart, FULL_TURN));
  if (arcs.size() > 1 && arcs.get(0).circle == owner) {
    BeltArc first = arcs.remove(0);
    BeltArc last = arcs.remove(arcs.size() - 1);
    arcs.add(new BeltArc(owner, last.start, first.end + FULL_TURN));
  }
  return arcs;
}

// Generate normals where two inside circles reach the same supporting line.
// At these angles, and only these angles, the outermost owner can change.
ArrayList<Double> tangentAngles() {
  ArrayList<Double> angles = new ArrayList<Double>();
  for (int i = 0; i < circles.size(); i++) {
    Circle first = circles.get(i);
    if (first.outside) {
      continue;
    }
    for (int j = i + 1; j < circles.size(); j++) {
      Circle second = circles.get(j);
      if (second.outside) {
        continue;
      }
      double dx = second.x - first.x;
      double dy = second.y - first.y;
      double distance = Math.hypot(dx, dy);
      double radiusDifference = first.radius - second.radius;
      if (distance <= Math.abs(radiusDifference)) {
        continue;
      }

      // Both circles reach the same support line when
      // dx*cos(angle) + dy*sin(angle) = first.radius - second.radius.
      double direction = Math.atan2(dy, dx);
      double offset = Math.acos(radiusDifference / distance);
      angles.add(normalizeAngle(direction - offset));
      angles.add(normalizeAngle(direction + offset));
    }
  }
  angles.removeIf(angle -> angle == 0.0d);
  Collections.sort(angles);
  angles.add(0, 0.0d);
  angles.add(FULL_TURN);
  return angles;
}

// Wrap angles to [0, 2π) so interval and sweep comparisons also work across zero.
double normalizeAngle(double angle) {
  return (angle % FULL_TURN + FULL_TURN) % FULL_TURN;
}

// The support value in direction n is center dot n plus radius. The maximum determines the hull boundary.
Circle outermostCircle(double angle) {
  double nx = Math.cos(angle);
  double ny = Math.sin(angle);
  Circle outermost = circles.get(0);
  double best = Double.NEGATIVE_INFINITY;
  for (Circle circle : circles) {
    if (circle.outside) {
      continue;
    }
    double support = circle.x * nx + circle.y * ny + circle.radius;
    if (support > best) {
      best = support;
      outermost = circle;
    }
  }
  return outermost;
}

// Approximate the circular arc with cubic Béziers of at most 45 degrees.
// Control points follow the endpoint tangents. The signed radius and signed step make outside contacts concave.
void appendArc(Path2D.Double path, Circle circle, double start, double end) {
  int pieces = Math.max(1, (int) Math.ceil(Math.abs(end - start) / (Math.PI / 4)));
  double step = (end - start) / pieces;
  double radius = circle.signedRadius();
  double x = circle.x + radius * Math.cos(start);
  double y = circle.y + radius * Math.sin(start);
  // A change of circle joins the two contact points with a straight tangent.
  if (path.getCurrentPoint() == null) {
    path.moveTo(x, y);
  } else {
    path.lineTo(x, y);
  }

  // Render short circular arcs as cubic Beziers with matching end tangents.
  double handle = (4.0d / 3.0d) * radius * Math.tan(step / 4);
  for (int i = 0; i < pieces; i++) {
    double a = start + i * step;
    double b = start + (i + 1) * step;
    double nextX = circle.x + radius * Math.cos(b);
    double nextY = circle.y + radius * Math.sin(b);
    path.curveTo(
      x - handle * Math.sin(a), y + handle * Math.cos(a),
      nextX + handle * Math.sin(b), nextY - handle * Math.cos(b),
      nextX, nextY
    );
    x = nextX;
    y = nextY;
  }
}

// Find the nearest point on the loop by flattening its curves to subpixel segments.
// Project the point onto each segment of a flattened copy and keep the nearest projection.
// This is used for relocating a flipped circle, not for constructing the tangent contact.
double[] nearestBoundary(java.awt.Shape shape, double x, double y) {
  double[] coords = new double[6];
  double[] nearest = new double[2];
  double startX = 0, startY = 0, lastX = 0, lastY = 0;
  double best = Double.POSITIVE_INFINITY;
  for (PathIterator it = shape.getPathIterator(null, 0.1d); !it.isDone(); it.next()) {
    int segment = it.currentSegment(coords);
    if (segment == PathIterator.SEG_MOVETO) {
      startX = lastX = coords[0];
      startY = lastY = coords[1];
      continue;
    }
    double endX = segment == PathIterator.SEG_CLOSE ? startX : coords[0];
    double endY = segment == PathIterator.SEG_CLOSE ? startY : coords[1];
    double dx = endX - lastX;
    double dy = endY - lastY;
    double lengthSquared = dx * dx + dy * dy;
    if (lengthSquared > 0) {
      double t = Math.max(0, Math.min(1, ((x - lastX) * dx + (y - lastY) * dy) / lengthSquared));
      double px = lastX + t * dx;
      double py = lastY + t * dy;
      double distance = Math.hypot(x - px, y - py);
      if (distance < best) {
        best = distance;
        nearest[0] = px;
        nearest[1] = py;
      }
    }
    lastX = endX;
    lastY = endY;
  }
  return nearest;
}

// Insert one outside obstacle between neighboring support arcs using two signed common tangents.
// Prefer its previous branch. If the hull splits or an anchor leaves it, search only the related stretch.
// Try a lift-off candidate if the ordinary contact fails. It skips one outside support only when the new path clears it.
// A successful candidate updates the locks. An obstacle that no longer intersects the incoming band releases them.
ArrayList<BeltArc> pressBand(ArrayList<BeltArc> arcs, Circle obstacle) {
  BandOutline original = new BandOutline(traceBand(arcs));
  // Test against the band before this circle bends it, so the lock
  // stays active throughout the indentation and releases on retreat.
  if (!original.overlaps(obstacle, obstacle.radius)) {
    obstacle.edgeFrom = obstacle.edgeTo = null;
    obstacle.branchFrom = obstacle.branchTo = null;
    return arcs;
  }
  if (arcs.size() < 2) {
    return arcs;
  }

  ArrayList<BeltArc> best = arcs;
  double bestDistance = Double.POSITIVE_INFINITY;
  Circle bestFrom = null, bestTo = null;
  int lockedStart = -1, lockedEnd = -1;
  if (obstacle.edgeFrom != null) {
    for (int i = 0; i < arcs.size(); i++) {
      Circle owner = arcs.get(i).circle;
      if (owner == obstacle.edgeFrom) {
        lockedStart = i;
      }
      if (owner == obstacle.edgeTo) {
        lockedEnd = i;
      }
    }
    if (lockedStart < 0 && lockedEnd < 0) {
      return arcs;
    }
  }
  boolean keepBranch = hasBranch(arcs, obstacle);
  boolean lostAnchor = obstacle.edgeFrom != null && (lockedStart < 0 || lockedEnd < 0);
  for (int candidateIndex = 0; candidateIndex < 2 * arcs.size(); candidateIndex++) {
    boolean liftOff = candidateIndex >= arcs.size();
    if (liftOff && (bestFrom != null || arcs.size() < 3)) {
      break;
    }
    int i = candidateIndex % arcs.size();
    int middle = (i + 1) % arcs.size();
    int next = (i + (liftOff ? 2 : 1)) % arcs.size();
    BeltArc a = arcs.get(i);
    BeltArc b = arcs.get(next);
    BeltArc lifted = liftOff ? arcs.get(middle) : null;
    // An inside endpoint can lose contact too, but only on its locked branch.
    boolean dropsAnchor = liftOff && !lifted.circle.outside
      && ((middle == lockedStart && next == lockedEnd)
        || (i == lockedStart && middle == lockedEnd));
    if (liftOff && !lifted.circle.outside && !dropsAnchor) {
      continue;
    }
    // The original edge can split when another inside circle reaches the hull.
    // Keep the search on that forward stretch between the original anchors.
    int distanceFromStart = (i - lockedStart + arcs.size()) % arcs.size();
    int lockedLength = (lockedEnd - lockedStart + arcs.size()) % arcs.size();
    if (lostAnchor && !keepBranch && (lockedStart >= 0 ? i != lockedStart : next != lockedEnd)) {
      continue;
    }
    if (!lostAnchor && lockedStart >= 0 && distanceFromStart >= lockedLength
      && !(liftOff && middle == lockedStart)) {
      continue;
    }
    // Prefer the last successful segment while it still exists. A split or
    // merge removes that segment, so only then choose within the locked span.
    boolean sameBranch = a.circle == obstacle.branchFrom && b.circle == obstacle.branchTo;
    boolean liftsBranch = liftOff && ((a.circle == obstacle.branchFrom && lifted.circle == obstacle.branchTo)
      || (lifted.circle == obstacle.branchFrom && b.circle == obstacle.branchTo));
    if (keepBranch && !sameBranch && !liftsBranch) {
      continue;
    }

    double entry = tangentNormal(a.circle, obstacle);
    double exit = tangentNormal(obstacle, b.circle);
    double endA = a.circle.outside
      ? a.start - normalizeAngle(a.start - entry)
      : liftOff ? a.start + normalizeAngle(entry - a.start) : a.end + normalizeAngle(entry - a.end);
    double startB = b.circle.outside
      ? b.end + normalizeAngle(exit - b.end)
      : liftOff ? b.end - normalizeAngle(b.end - exit) : b.start - normalizeAngle(b.start - exit);
    double contact = normalizeAngle(entry - exit);
    boolean fitsA = a.circle.outside ? endA >= a.end - 1e-8 : endA - a.end < Math.PI;
    boolean fitsB = b.circle.outside ? startB <= b.start + 1e-8 : b.start - startB < Math.PI;
    if (!(fitsA && fitsB && Double.isFinite(contact))) {
      continue;
    }

    double ra = a.circle.signedRadius();
    double rb = b.circle.signedRadius();
    double ax = a.circle.x + ra * Math.cos(a.end);
    double ay = a.circle.y + ra * Math.sin(a.end);
    double bx = b.circle.x + rb * Math.cos(b.start);
    double by = b.circle.y + rb * Math.sin(b.start);
    double distance = Line2D.ptSegDistSq(ax, ay, bx, by, obstacle.x, obstacle.y);
    if (distance >= bestDistance) {
      continue;
    }

    ArrayList<BeltArc> candidate = new ArrayList<BeltArc>(arcs);
    BeltArc entryArc = new BeltArc(a.circle, a.start, endA);
    candidate.set(i, entryArc);
    candidate.set(next, new BeltArc(b.circle, startB, b.end));
    if (liftOff) {
      candidate.remove(middle);
    }
    candidate.add(candidate.indexOf(entryArc) + 1, new BeltArc(obstacle, entry, entry - contact));

    // An inside circle can catch a tangent as it moves into the indentation.
    // Give it its own contact arc before checking whether the route fits.
    for (int pass = 0; pass < circles.size(); pass++) {
      if (!insertInsideContact(candidate)) {
        break;
      }
    }
    BandOutline result = new BandOutline(traceBand(candidate));
    if ((!liftOff || dropsAnchor || !result.overlaps(lifted.circle, lifted.circle.radius - CONTACT_TOLERANCE))
      && fitsBand(original, result, obstacle)) {
      best = candidate;
      bestDistance = distance;
      bestFrom = a.circle;
      bestTo = b.circle;
    }
  }
  if (bestFrom != null) {
    if (obstacle.edgeFrom == null || lostAnchor
      || best.stream().noneMatch(arc -> arc.circle == obstacle.edgeFrom)
      || best.stream().noneMatch(arc -> arc.circle == obstacle.edgeTo)) {
      obstacle.edgeFrom = bestFrom;
      obstacle.edgeTo = bestTo;
    }
    obstacle.branchFrom = bestFrom;
    obstacle.branchTo = bestTo;
  }
  return best;
}

// Share one lazily sampled outline among all clearance checks for the same candidate.
// The underlying cubic path is retained for point containment, loop topology, and rendering.
class BandOutline {
  final Path2D.Double path;
  double[] points;
  int size;

  BandOutline(Path2D.Double path) {
    this.path = path;
  }

  // Store the flattened points as x/y pairs. Skip duplicates so the closing segment is tested just once.
  void sampleBoundary() {
    points = new double[128];
    double[] point = new double[2];
    for (PathIterator it = path.getPathIterator(null, OUTLINE_FLATNESS); !it.isDone(); it.next()) {
      if (it.currentSegment(point) == PathIterator.SEG_CLOSE) {
        continue;
      }
      if (size == 0 || Math.hypot(point[0] - points[size - 2], point[1] - points[size - 1]) > 1e-7) {
        if (size == points.length) {
          points = Arrays.copyOf(points, size * 2);
        }
        points[size++] = point[0];
        points[size++] = point[1];
      }
    }
    if (size > 2 && Math.hypot(points[0] - points[size - 2], points[1] - points[size - 1]) <= 1e-7) {
      size -= 2;
    }
  }

  // Quickly reject a distant disk by its bounding rectangle. An overlap then requires center containment or a boundary hit.
  boolean overlaps(Circle circle, double radius) {
    return path.intersects(circle.x - radius, circle.y - radius, radius * 2, radius * 2)
      && (path.contains(circle.x, circle.y) || crossesDisk(circle, radius));
  }

  // Reject distant segments by their bounds before doing the point-to-segment distance test.
  // Compare squared distances to avoid square roots in the inner loop.
  boolean crossesDisk(Circle circle, double radius) {
    if (points == null) {
      sampleBoundary();
    }
    double limit = radius * radius;
    for (int i = 0, j = size - 2; i < size; j = i, i += 2) {
      double ax = points[j], ay = points[j + 1], bx = points[i], by = points[i + 1];
      if (minDistanceToRange(circle.x, ax, bx) < radius
        && minDistanceToRange(circle.y, ay, by) < radius
        && Line2D.ptSegDistSq(ax, ay, bx, by, circle.x, circle.y) < limit) {
        return true;
      }
    }
    return false;
  }

}

// Return the gap to a segment's one-dimensional span, with a nonpositive value when the coordinate lies within it.
double minDistanceToRange(double p, double a, double b) {
  return Math.max(Math.min(a, b) - p, p - Math.max(a, b));
}

// Look for the existing directed pair, including the pair that crosses the end of the cyclic list.
boolean hasBranch(ArrayList<BeltArc> arcs, Circle obstacle) {
  if (obstacle.branchFrom == null) {
    return false;
  }
  for (int i = 0; i < arcs.size(); i++) {
    if (arcs.get(i).circle == obstacle.branchFrom
      && arcs.get((i + 1) % arcs.size()).circle == obstacle.branchTo) {
      return true;
    }
  }
  return false;
}

// An inside circle may catch a tangent during an indentation. Insert its positive arc and recompute both joins.
// Reject excessive sweep changes to keep this repair local and avoid winding the band around the wrong side.
boolean insertInsideContact(ArrayList<BeltArc> route) {
  for (int i = 0; i < route.size(); i++) {
    int next = (i + 1) % route.size();
    BeltArc from = route.get(i);
    BeltArc to = route.get(next);
    double ra = from.circle.signedRadius();
    double rb = to.circle.signedRadius();
    double ax = from.circle.x + ra * Math.cos(from.end);
    double ay = from.circle.y + ra * Math.sin(from.end);
    double bx = to.circle.x + rb * Math.cos(to.start);
    double by = to.circle.y + rb * Math.sin(to.start);
    for (Circle circle : circles) {
      if (circle.outside || route.stream().anyMatch(arc -> arc.circle == circle)
        || Line2D.ptSegDistSq(ax, ay, bx, by, circle.x, circle.y) >= circle.radius * circle.radius) {
        continue;
      }
      double entry = tangentNormal(from.circle, circle);
      double exit = tangentNormal(circle, to.circle);
      int fromTurn = from.circle.outside ? -1 : 1;
      int toTurn = to.circle.outside ? -1 : 1;
      double fromSweep = normalizeAngle(fromTurn * (entry - from.start));
      double toSweep = normalizeAngle(toTurn * (to.end - exit));
      double contact = normalizeAngle(exit - entry);
      // Reject turns that reverse the route or wind almost all the way around.
      if (!(contact <= Math.PI && fromSweep <= Math.abs(from.end - from.start) + Math.PI / 2
        && toSweep <= Math.abs(to.end - to.start) + Math.PI / 2)) {
        continue;
      }
      route.set(i, new BeltArc(from.circle, from.start, from.start + fromTurn * fromSweep));
      route.set(next, new BeltArc(to.circle, to.end - toTurn * toSweep, to.end));
      route.add(i + 1, new BeltArc(circle, entry, entry + contact));
      return true;
    }
  }
  return false;
}

// Negative radius places an outside circle on the opposite side of the tangent.
// Solve the support equality for a directed tangent. The signed radii put inside and outside circles on their respective sides.
// Return NaN when the requested tangent is degenerate or does not exist.
double tangentNormal(Circle from, Circle to) {
  double dx = to.x - from.x;
  double dy = to.y - from.y;
  double fromRadius = from.signedRadius();
  double toRadius = to.signedRadius();
  double distance = Math.hypot(dx, dy);
  if (distance <= Math.abs(fromRadius - toRadius)) {
    return Double.NaN;
  }
  return Math.atan2(dy, dx) - Math.acos((fromRadius - toRadius) / distance);
}

// Verify that inside disks stay enclosed and the active outside disk remains clear.
// Other outside disks awaiting a turn may already overlap the old route. Permit those while resolving contacts one at a time.
// Use Java2D's filled area to validate that the resulting path bounds one nonempty region.
boolean fitsBand(BandOutline original, BandOutline result, Circle obstacle) {
  for (Circle circle : circles) {
    double r = circle.radius - CONTACT_TOLERANCE;
    if (circle.outside) {
      if (result.overlaps(circle, r)
        && (circle == obstacle || !original.overlaps(circle, r))) {
        return false;
      }
    } else if (!result.path.contains(circle.x, circle.y) || result.crossesDisk(circle, r)) {
      return false;
    }
  }
  Area closed = new Area(result.path);
  return !closed.isEmpty() && closed.isSingular();
}

// A route element stores its circle and two signed-sweep angles. The connector to the next element is implicit.
class BeltArc {
  final Circle circle;
  final double start, end;

  BeltArc(Circle circle, double start, double end) {
    this.circle = circle;
    this.start = start;
    this.end = end;
  }
}

// Input, placement, and collision constraints

// Switch role with Ctrl+F. On an outward flip, use the closest hull edge to move the circle just past the band.
// Retain at least one inside circle and reject the destination if another disk occupies it.
void flipCircle(Circle circle) {
  if (circle.outside) {
    clearEdgeLocks(circle);
    circle.outside = false;
    keepCentersOnCanvas();
    return;
  }

  int insideCount = 0;
  for (Circle candidate : circles) {
    if (!candidate.outside) {
      insideCount++;
    }
  }
  if (insideCount <= 1) {
    return;
  }

  Path2D.Double hull = buildHull();
  double[] edge = nearestBoundary(hull, circle.x, circle.y);
  double dx = edge[0] - circle.x;
  double dy = edge[1] - circle.y;
  double distance = Math.hypot(dx, dy);
  if (distance > 0) {
    double clearance = circle.radius + 2;
    float x = (float) (edge[0] + clearance * dx / distance);
    float y = (float) (edge[1] + clearance * dy / distance);
    if (!fitsCircle(circle, x, y, circle.radius)) {
      return;
    }
    circle.x = x;
    circle.y = y;
  }
  clearEdgeLocks(circle);
  circle.outside = true;
}

// A sidebar press uses UI hit testing. A canvas press selects the closest eligible disk and starts an offset-preserving drag.
void mousePressed() {
  if (mouseButton != LEFT) {
    return;
  }

  if (mouseX >= canvasWidth()) {
    handlePanelClick();
    return;
  }

  draggedCircle = circleAtMouse();
  selectCircle(draggedCircle);
  if (draggedCircle >= 0) {
    Circle circle = circles.get(draggedCircle);
    dragOffsetX = circle.x - mouseX;
    dragOffsetY = circle.y - mouseY;
  }
}

// Dispatch the add button, page buttons, and visible rows. Adding searches for room before changing the model.
void handlePanelClick() {
  int x = mouseX - canvasWidth() - PANEL_PADDING;
  if (x < 0 || x >= PANEL_WIDTH - 2 * PANEL_PADDING) {
    return;
  }

  if (mouseY >= ADD_TOP && mouseY < ADD_TOP + ADD_HEIGHT) {
    if (circles.size() >= MAX_CIRCLES) {
      return;
    }
    Circle added = findRoomForCircle();
    if (added == null) {
      return;
    }
    circles.add(added);
    nextColor = (nextColor + 1) % CIRCLE_COLORS.length;
    selectCircle(circles.size() - 1);
  } else if (mouseY >= height - 62 && mouseY < height - 32 && lastPageStart() > 0) {
    if (x < 92) {
      firstVisibleCircle = max(0, firstVisibleCircle - visibleRows());
    } else if (x >= 102) {
      firstVisibleCircle = min(lastPageStart(), firstVisibleCircle + visibleRows());
    }
  } else if (mouseY >= rowTop(0) && mouseY < rowTop(visibleRows())) {
    int index = firstVisibleCircle + (mouseY - rowTop(0)) / ROW_HEIGHT;
    if (index < circles.size()) {
      selectCircle(index);
    }
  }
}

// Dispatch the two Ctrl shortcuts and remove any edge references invalidated by deletion.
void keyPressed(KeyEvent event) {
  if (!event.isControlDown() || selectedCircle < 0) {
    return;
  }
  Circle selected = circles.get(selectedCircle);
  if (event.getKeyCode() == java.awt.event.KeyEvent.VK_F && !event.isAutoRepeat()) {
    flipCircle(selected);
  }
  if (event.getKeyCode() == java.awt.event.KeyEvent.VK_D && circles.size() > MIN_CIRCLES) {
    clearEdgeLocks(selected);
    circles.remove(selectedCircle);
    if (circles.stream().allMatch(circle -> circle.outside)) {
      circles.get(0).outside = false;
    }
    selectedCircle = -1;
    draggedCircle = -1;
    firstVisibleCircle = min(firstVisibleCircle, lastPageStart());
  }
}

// Clear locks that depend on a circle whose identity is leaving its current role or the model.
void clearEdgeLocks(Circle changed) {
  for (Circle circle : circles) {
    if (circle == changed || circle.edgeFrom == changed || circle.edgeTo == changed) {
      circle.edgeFrom = circle.edgeTo = null;
      circle.branchFrom = circle.branchTo = null;
    } else if (circle.branchFrom == changed || circle.branchTo == changed) {
      circle.branchFrom = circle.branchTo = null;
    }
  }
}

// Clamp to the canvas and clip the entire movement to the first disk collision before solving the band.
void mouseDragged() {
  if (draggedCircle >= 0) {
    Circle circle = circles.get(draggedCircle);
    float targetX = constrain(mouseX + dragOffsetX, 16, canvasWidth() - 16);
    float targetY = constrain(mouseY + dragOffsetY, 16, height - 16);
    double travel = collisionFreeTravel(circle, targetX, targetY);
    targetX = (float) (circle.x + travel * (targetX - circle.x));
    targetY = (float) (circle.y + travel * (targetY - circle.y));
    if (circle.outside) {
      dragOutsideCircle(circle, targetX, targetY);
    } else if (fitsCircle(circle, targetX, targetY, circle.radius)) {
      dragInsideCircle(circle, targetX, targetY);
    }
  }
}

// Try the collision-free destination first. If it would lose an active indentation, probe intermediate positions.
// Refine near the first rejected position so the circle can approach the limiting configuration without a coarse visible step.
void dragInsideCircle(Circle circle, float targetX, float targetY) {
  ArrayList<Circle> pressing = pressingCircles();
  if (pressing.isEmpty()) {
    circle.x = targetX;
    circle.y = targetY;
    return;
  }

  float startX = circle.x, startY = circle.y;
  // The drag target has already been clipped to its collision-free travel.
  // Most moves need just one wrap calculation, even across a hull change.
  if (tryInsidePosition(circle, targetX, targetY, pressing)) {
    return;
  }
  int steps = max(1, ceil(dist(startX, startY, targetX, targetY) / 8));
  for (int i = 1; i <= steps; i++) {
    float x = lerp(startX, targetX, (float) i / steps);
    float y = lerp(startY, targetY, (float) i / steps);
    if (i == steps || !tryInsidePosition(circle, x, y, pressing)) {
      // Close the gap to the last valid position without a visible step.
      for (int refine = 0; refine < 4; refine++) {
        float midX = (circle.x + x) / 2;
        float midY = (circle.y + y) / 2;
        if (!tryInsidePosition(circle, midX, midY, pressing)) {
          x = midX;
          y = midY;
        }
      }
      return;
    }
  }
}

// A trial solve can mutate edge locks. Roll back both position and locks if this trial loses an existing contact.
boolean tryInsidePosition(Circle circle, float x, float y, ArrayList<Circle> pressing) {
  if (!fitsCircle(circle, x, y, circle.radius)) {
    return false;
  }
  float previousX = circle.x, previousY = circle.y;
  EdgeLocks locks = new EdgeLocks();
  circle.x = x;
  circle.y = y;
  if (!keepsContacts(pressing, wrappedArcs(), null)) {
    circle.x = previousX;
    circle.y = previousY;
    locks.restore();
    return false;
  }
  return true;
}

// Read the circles that actually have concave arcs in the current solution.
ArrayList<Circle> pressingCircles() {
  ArrayList<Circle> pressing = new ArrayList<Circle>();
  for (BeltArc arc : wrappedArcs()) {
    if (arc.circle.outside) {
      pressing.add(arc.circle);
    }
  }
  return pressing;
}

// Verify that a tentative route preserves active indentations. A shrinking outside circle can legitimately retract.
boolean keepsContacts(ArrayList<Circle> pressing, ArrayList<BeltArc> route, Circle retracting) {
  for (Circle outside : pressing) {
    if (outside == retracting && outside.edgeFrom == null) {
      continue;
    }
    if (route.stream().noneMatch(arc -> arc.circle == outside)) {
      return false;
    }
  }
  return true;
}

// Disk tangency is allowed. Strictly smaller center distance than the sum of radii means overlap.
boolean fitsCircle(Circle subject, float x, float y, int radius) {
  for (Circle other : circles) {
    if (other != subject && Math.hypot((double) x - other.x, (double) y - other.y) < radius + other.radius) {
      return false;
    }
  }
  return true;
}

// Try the center first, then sample concentric rings for a position that stays on the canvas and clears every disk.
Circle findRoomForCircle() {
  float cx = canvasWidth() / 2.0;
  float cy = height / 2.0;
  int radius = 60;
  int tint = CIRCLE_COLORS[nextColor];
  if (fitsCircle(null, cx, cy, radius)) {
    return new Circle(cx, cy, radius, tint);
  }

  // Search outward from the center for a free spot on the canvas.
  for (int reach = 8; reach <= max(canvasWidth(), height); reach += 8) {
    int samples = ceil(TWO_PI * reach / 8);
    for (int i = 0; i < samples; i++) {
      float angle = TWO_PI * i / samples;
      float x = cx + reach * cos(angle);
      float y = cy + reach * sin(angle);
      if (x >= radius && x <= canvasWidth() - radius && y >= radius && y <= height - radius
        && fitsCircle(null, x, y, radius)) {
        return new Circle(x, y, radius, tint);
      }
    }
  }
  return null;
}

// Solve the swept disk collision against each stationary disk using the sum of radii.
// For each disk, project its center along and across the drag ray, then take the earliest forward contact.
double collisionFreeTravel(Circle circle, float targetX, float targetY) {
  double dx = (double) targetX - circle.x;
  double dy = (double) targetY - circle.y;
  double length = Math.hypot(dx, dy);
  if (length == 0) {
    return 1;
  }
  double ux = dx / length, uy = dy / length;
  double limit = length;
  for (Circle other : circles) {
    if (other == circle) {
      continue;
    }
    double x = (double) other.x - circle.x, y = (double) other.y - circle.y;
    double along = x * ux + y * uy;
    double across = x * uy - y * ux;
    double sum = circle.radius + other.radius;
    if (along > 0 && Math.abs(across) < sum) {
      double contact = along - Math.sqrt(sum * sum - across * across);
      if (contact < limit) {
        // Leave enough clearance for the final conversion to float.
        limit = Math.max(0, contact - 0.001d);
      }
    }
  }
  return limit / length;
}

// Probe in short steps so an outside circle can acquire or release a branch during a single mouse event.
// Roll back an invalid step and keep the most recent valid position.
void dragOutsideCircle(Circle circle, float targetX, float targetY) {
  float startX = circle.x, startY = circle.y;
  int steps = max(1, ceil(dist(startX, startY, targetX, targetY) / 8));
  for (int i = 1; i <= steps; i++) {
    float previousX = circle.x, previousY = circle.y;
    EdgeLocks locks = new EdgeLocks();
    circle.x = lerp(startX, targetX, (float) i / steps);
    circle.y = lerp(startY, targetY, (float) i / steps);
    if (!fitsCircle(circle, circle.x, circle.y, circle.radius)
      || (circle.edgeFrom != null && !outsideDragFits(circle))) {
      circle.x = previousX;
      circle.y = previousY;
      locks.restore();
      return;
    }
    if (circle.edgeFrom == null) {
      wrappedArcs();
    }
  }
}

// Use slightly inset clearance to tolerate the subpixel difference between a mathematical arc and its rendered Bézier.
boolean outsideDragFits(Circle circle) {
  // Ignore subpixel overlap at a tangent due to the cubic approximation.
  double r = circle.radius - CONTACT_TOLERANCE;
  wrappedArcs();
  return !cachedBand.outline().overlaps(circle, r);
}

// End the drag while leaving the circle selected for resizing and shortcuts.
void mouseReleased() {
  draggedCircle = -1;
}

// Convert wheel notches to radius changes, constrained by the configured size limits and neighboring disks.
void mouseWheel(MouseEvent event) {
  if (selectedCircle >= 0) {
    Circle circle = circles.get(selectedCircle);
    int radius = constrain(circle.radius - event.getCount() * RADIUS_STEP, MIN_RADIUS, MAX_RADIUS);
    for (Circle other : circles) {
      if (other != circle) {
        int clearance = (int) Math.floor(Math.hypot((double) circle.x - other.x, (double) circle.y - other.y)
          - other.radius);
        radius = min(radius, clearance);
      }
    }
    resizeCircle(circle, max(MIN_RADIUS, radius));
  }
}

// Test the requested resize one pixel at a time when contacts matter.
// If an increment breaks a route, restore the last valid radius and edge locks.
void resizeCircle(Circle circle, int targetRadius) {
  if (circle.radius == targetRadius) {
    return;
  }
  ArrayList<Circle> pressing = pressingCircles();
  int step = targetRadius > circle.radius ? 1 : -1;
  Circle retracting = step < 0 && circle.outside ? circle : null;
  if (pressing.isEmpty() && (!circle.outside || step < 0)) {
    circle.radius = targetRadius;
    return;
  }

  while (circle.radius != targetRadius) {
    EdgeLocks locks = new EdgeLocks();
    circle.radius += step;
    ArrayList<BeltArc> route = wrappedArcs();
    if (!keepsContacts(pressing, route, retracting)
      || (circle.outside && step > 0 && !outsideDragFits(circle))) {
      circle.radius -= step;
      locks.restore();
      return;
    }
  }
}

// A small checkpoint for speculative solving. Lists and identities stay fixed during a drag or resize trial.
class EdgeLocks {
  final Circle[][] anchors = new Circle[circles.size()][4];

  EdgeLocks() {
    for (int i = 0; i < circles.size(); i++) {
      Circle circle = circles.get(i);
      anchors[i][0] = circle.edgeFrom;
      anchors[i][1] = circle.edgeTo;
      anchors[i][2] = circle.branchFrom;
      anchors[i][3] = circle.branchTo;
    }
  }

  void restore() {
    for (int i = 0; i < circles.size(); i++) {
      Circle circle = circles.get(i);
      circle.edgeFrom = anchors[i][0];
      circle.edgeTo = anchors[i][1];
      circle.branchFrom = anchors[i][2];
      circle.branchTo = anchors[i][3];
    }
  }
}

// Choose the nearest center among circles under the pointer. On an exact tie, prefer the current selection.
int circleAtMouse() {
  int nearest = -1;
  float closestDistance = Float.POSITIVE_INFINITY;
  for (int i = 0; i < circles.size(); i++) {
    Circle circle = circles.get(i);
    float distance = dist(mouseX, mouseY, circle.x, circle.y);
    if (distance <= circle.radius
      && (distance < closestDistance || (distance == closestDistance && i == selectedCircle))) {
      closestDistance = distance;
      nearest = i;
    }
  }
  return nearest;
}

// The editable disk and its contact state. Edge anchors bound the allowed stretch of band.
// Branch anchors remember the currently chosen segment within that stretch.
class Circle {
  float x, y;
  int radius;
  boolean outside;
  Circle edgeFrom, edgeTo;
  Circle branchFrom, branchTo;
  final int tint;

  Circle(float x, float y, int radius, int tint) {
    this.x = x;
    this.y = y;
    this.radius = radius;
    this.tint = tint;
  }

  // Use a negative radius only in tangent and arc math. Drawing disk size and overlap checks use the positive radius.
  double signedRadius() {
    return outside ? -radius : radius;
  }
}
