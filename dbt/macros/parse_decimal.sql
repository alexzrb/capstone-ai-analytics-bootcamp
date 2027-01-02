{#-
  Converts a raw text amount into NUMBER(18, scale); scale defaults to 2.
  Use a higher scale for rates and probabilities, e.g. parse_decimal('"PD"', 6).

  Expected source format (the documented contract for amounts):
    optional minus sign, digits only, no thousands separator,
    optionally a comma followed by decimals.
    Valid:   1234   1234,56   -12,5   0
    Invalid: 1.234,56   1234.56   1,234.56   12,   abc

  Values that do not match return NULL. For cash-flow amounts they are caught
  by rule F02 (date or amount empty or could not be parsed) and quarantined.
-#}
{% macro parse_decimal(column_name, scale=2) %}
    case
        when regexp_like(trim({{ column_name }}), '{{ var("raw_amount_pattern") }}')
            then try_to_number(replace(trim({{ column_name }}), ',', '.'), 18, {{ scale }})
        else null
    end
{% endmacro %}
