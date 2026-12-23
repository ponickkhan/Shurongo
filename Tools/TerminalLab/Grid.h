#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Small, deliberately private test surface. No SSH or PTY handles.
typedef struct LabGrid LabGrid;
typedef struct {
    uint32_t glyph, fg, bg, reserved;
} LabCell;
LabGrid *lab_create(uint16_t cols, uint16_t rows);
void lab_destroy(LabGrid *grid);
void lab_write(LabGrid *grid, const uint8_t *data, size_t count);
bool lab_resize(LabGrid *grid, uint16_t cols, uint16_t rows);
bool lab_scroll(LabGrid *grid, int lines);
bool lab_snapshot(LabGrid *grid, LabCell *dest, size_t count);
