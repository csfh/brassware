-- Layout: the spacing every part of Atelier's page uses, so the gaps are the same wherever you look. Four sizes:
--   GAP     neighbours: controls side by side, a control and what hangs under it, rows of a list
--   GROUP   groups apart: the page margin, the header, the preset bar, the tabs
--   INSET   the padding inside a bordered box, from its border to what it holds
--   CONTROL the height buttons and boxes are made at
-- Set closer on purpose, at half a GAP (4): a title over its line, a caption over its box, the rows of a list (Presets
-- tab) and the buttons of the Media sidebar (2, they are a column of one control).

local _, ns = ...

ns.Layout = {
    GAP = 8,
    GROUP = 16,
    INSET = 10,
    CONTROL = 22,
}
