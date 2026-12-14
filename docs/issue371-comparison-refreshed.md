# Issue 371 eyeball comparison - the measured pass

Filed by Maya (tester) on 14 Dec 2026, from Peter's retaken capture pair
on this branch at e851f937: the built page at the composed head
3b47ced5 and the designer's refreshed after mock, both renders
1280 x 810. This pass supersedes the accounting filed earlier today:
with the mock refreshed onto the composed base, the pair measures
directly.

## The measure

Whole page: 99.642 percent of pixels match at a tolerance of 16 per
channel (99.617 percent at exact equality) - above the 99 percent bar
the eyeball requires.

Region by region:

- Rail: pixel-identical, 0 differing pixels. The intro stands as the
  one order sentence in both renders, and the rail below it is
  unchanged.
- Centre: pixel-identical, 0 differing pixels.
- Guidance panel: pixel-identical, 0 differing pixels.
- Top bar: all 3,710 differing pixels stand in one bounding box,
  x 929-1260, y 14-44 - the signed-in user name, the capture seat's
  login against the mock's static name. A session artefact, accounted
  as such in every round; it is not a difference in the design.

## Verdict from the tester's side

The built page is the approved design at the measured bar. The
comparison goes to the manager for the designer's check, which
discharges the eyeball.
