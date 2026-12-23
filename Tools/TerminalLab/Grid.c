#include "Grid.h"
#include <ghostty/vt.h>
#include <stdlib.h>

struct LabGrid {
    GhosttyTerminal vt;
    GhosttyRenderState state;
    GhosttyRenderStateRowIterator rows;
    GhosttyRenderStateRowCells cells;
    uint16_t width, height;
};

void lab_destroy(LabGrid *g) {
    if (!g) return;
    if (g->cells) ghostty_render_state_row_cells_free(g->cells);
    if (g->rows) ghostty_render_state_row_iterator_free(g->rows);
    if (g->state) ghostty_render_state_free(g->state);
    if (g->vt) ghostty_terminal_free(g->vt);
    free(g);
}

LabGrid *lab_create(uint16_t cols, uint16_t rows) {
    LabGrid *g = calloc(1, sizeof *g);
    size_t history = 5000;
    if (!g || !cols || !rows ||
        ghostty_terminal_new(NULL, &g->vt, cols, rows) ||
        ghostty_terminal_set(g->vt, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, &history) ||
        ghostty_render_state_new(NULL, &g->state) ||
        ghostty_render_state_row_iterator_new(NULL, &g->rows) ||
        ghostty_render_state_row_cells_new(NULL, &g->cells)) {
        lab_destroy(g);
        return NULL;
    }
    g->width = cols;
    g->height = rows;
    return g;
}

void lab_write(LabGrid *g, const uint8_t *data, size_t count) {
    if (count) ghostty_terminal_vt_write(g->vt, data, count);
}

bool lab_resize(LabGrid *g, uint16_t cols, uint16_t rows) {
    if (!cols || !rows || ghostty_terminal_resize(g->vt, cols, rows, 18, 36)) return false;
    g->width = cols;
    g->height = rows;
    return true;
}

bool lab_scroll(LabGrid *g, int lines) {
    GhosttyTerminalScrollViewport change = {
        .tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA, .value = { .delta = lines }
    };
    return ghostty_terminal_scroll_viewport(g->vt, change) == GHOSTTY_SUCCESS;
}

static uint32_t rgb(GhosttyColorRgb c) {
    return ((uint32_t)c.r << 16) | ((uint32_t)c.g << 8) | c.b;
}

// Render one viewport per frame. Never retain borrowed row/cell data across updates.
bool lab_snapshot(LabGrid *g, LabCell *dest, size_t count) {
    if (count != (size_t)g->width * g->height || !dest) return false;
    GhosttyRenderStateCursor cursor = {.size = sizeof cursor};
    if (ghostty_render_state_update(g->state, g->vt) ||
        ghostty_render_state_get(g->state, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor) ||
        ghostty_render_state_get(g->state, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &g->rows)) return false;
    size_t i = 0;
    while (ghostty_render_state_row_iterator_next(g->rows)) {
        if (ghostty_render_state_row_get(g->rows, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &g->cells)) return false;
        while (ghostty_render_state_row_cells_next(g->cells)) {
            if (i >= count) return false;
            uint32_t cp = 0;
            GhosttyCodepointBuffer text = {.ptr = &cp, .cap = 1};
            GhosttyResult status = ghostty_render_state_row_cells_get(g->cells,
                GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, &text);
            if (status != GHOSTTY_SUCCESS && status != GHOSTTY_OUT_OF_SPACE) return false;
            // The test atlas only covers ASCII and two Powerline separators.
            uint32_t glyph = cp == 0xe0b0 ? 128 : cp == 0xe0b2 ? 129 : cp > 126 ? '?' : cp;
            GhosttyColorRgb fg, bg;
            LabCell cell = {.glyph = glyph, .fg = 0xd9e1ea, .bg = 0x10141a};
            if (!ghostty_render_state_row_cells_get(g->cells,GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR,&fg))
                cell.fg = rgb(fg);
            if (!ghostty_render_state_row_cells_get(g->cells,GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR,&bg))
                cell.bg = rgb(bg);
            if (cursor.visible && cursor.viewport_has_value &&
                cursor.viewport_y == i / g->width && cursor.viewport_x == i % g->width) {
                cell.bg = 0x669ffd;
                cell.fg = 0x10141a;
            }
            dest[i++] = cell;
        }
    }
    return i == count;
}
