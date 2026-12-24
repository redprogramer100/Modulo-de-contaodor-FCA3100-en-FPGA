# =============================================================================
# Restricciones de tiempo - contador IBMETRO (EP2C5T144C8, TimeQuest, Quartus 13.0)
# =============================================================================

# Oscilador de la placa: 50 MHz en el pin 17 (CLK0).
create_clock -name clk50 -period 20.000 -waveform {0.000 10.000} [get_ports {clk50_i}]

# Relojes generados por el PLL (pll_sys: 50 -> 100 MHz). Toma los nombres del altpll.
derive_pll_clocks

# Incertidumbre de reloj (jitter del PLL y del oscilador).
derive_clock_uncertainty

# -----------------------------------------------------------------------------
# Entradas asíncronas: pulsos, RX de UART, selector y botones.
# Todas pasan por un sincronizador de 2 FF en el RTL; no tienen relación de fase
# con el reloj, así que no se analizan.
# -----------------------------------------------------------------------------
set_false_path -from [get_ports {in_i[*]}]
set_false_path -from [get_ports {uart_rx_pc_i uart_rx_esp_i}]
set_false_path -from [get_ports {sw_selector_i btn_inicio_n btn_final_n btn_reset_n}]

# -----------------------------------------------------------------------------
# Salidas lentas: LED y TX de UART (115200 baudios, ~8.7 us por bit).
# -----------------------------------------------------------------------------
set_false_path -to [get_ports {led_contando_n led_error_n led_sin_contar_n led_manual_n led_auto_n}]
set_false_path -to [get_ports {uart_tx_pc_o uart_tx_esp_o}]

# LCD por I2C (lcd_estado, colector abierto; SDA pasa por 2 FF). Bus de ~100 kHz: sin análisis.
set_false_path -from [get_ports {lcd_sda_io lcd_scl_io}]
set_false_path -to   [get_ports {lcd_sda_io lcd_scl_io}]

# -----------------------------------------------------------------------------
# Configuracion estatica del interprete hacia el nucleo (CH:SRC, CH:EDGE, CH:FILT).
# Cambia solo por comando, con el nucleo en reposo o recalculando: sin analisis de
# un ciclo.
# -----------------------------------------------------------------------------
set_false_path -from [get_registers {*u_uart|src_r*}]
set_false_path -from [get_registers {*u_uart|edge_r*}]
set_false_path -from [get_registers {*u_uart|filt_r*}]
