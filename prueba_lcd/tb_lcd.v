`timescale 1ns/1ps
module tb_lcd;
    reg clk = 0; always #10 clk = ~clk;
    wire sda, scl;
    pullup(sda); pullup(scl);
    reg ack_low = 0;
    assign sda = ack_low ? 1'b0 : 1'bz;
    wire l1, l2, l3;
    prueba_lcd dut(.clk50_i(clk), .lcd_sda_io(sda), .lcd_scl_io(scl),
                   .led_contando_n(l1), .led_error_n(l2), .led_sin_contar_n(l3));
    // esclavo PCF8574 en 0x27
    integer nb; reg [7:0] b; reg activo; reg es_addr; reg ok;
    reg [7:0] pcf = 8'h00, pcf_prev = 8'h00; reg [3:0] hi; reg medio = 0;
    integer ncar = 0; integer nen = 0;
    always @(negedge sda) if (scl) begin nb = 0; b = 0; es_addr = 1; ok = 0; end
    always @(posedge scl) begin
        if (nb < 8) begin b = {b[6:0], sda}; nb = nb + 1; end
    end
    always @(negedge scl) begin
        if (nb == 8 && !ack_low) begin
            if (es_addr) ok = (b[7:1] == 7'h27);
            else if (ok) begin pcf_prev = pcf; pcf = b; end
            if (ok) ack_low <= 1;
            nb = 9;
        end else if (nb == 9) begin
            ack_low <= 0; nb = 0; b = 0; es_addr = 0;
        end
    end
    // decodificar el HD44780: flanco de bajada de EN (bit 2)
    always @(pcf) if (pcf_prev[2] && !pcf[2]) begin
        nen = nen + 1;
        if (nen <= 4) $write("<%h>", pcf[7:4]);
        else if (!medio) begin hi = pcf[7:4]; medio = 1; end
        else begin
            medio = 0;
            if (pcf[0]) begin $write("%c", {hi, pcf[7:4]}); ncar = ncar + 1; end
            else $write("[%h]", {hi, pcf[7:4]});
        end
    end
    initial begin
        #200_000_000;  // 200 ms
        $display("\nLED hallado=%b error=%b caracteres=%0d", ~l1, ~l2, ncar);
        $finish;
    end
endmodule
