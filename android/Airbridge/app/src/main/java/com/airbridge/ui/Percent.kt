package com.airbridge.ui

import java.text.NumberFormat

/** "82%", or "82 %" in languages that put a space there. */
fun percentText(percent: Int): String = NumberFormat.getPercentInstance().format(percent / 100.0)
