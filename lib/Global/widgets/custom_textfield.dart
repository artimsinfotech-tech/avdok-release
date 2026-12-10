import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

class CustomTextField extends StatelessWidget {
  final TextEditingController? controller;
  final String? title;
  final String hintText;
  final bool showLeadingIcon;
  final IconData? leadingIcon;
  final bool showTrailingIcon;
  final IconData? trailingIcon;
  final bool validate;
  final bool isRequired;
  final TextCapitalization capitalization;
  final bool isOnlyNumber;
  final bool isOnlyText;
  final bool isPhone;
  final bool isEmail;
  final bool isPincode;
  final bool isPan;
  final bool isGst;
  final bool isUpperCaseAlphanumeric;
  final bool isUpperCase;
  final bool isNumberWithSlash;
  final bool readOnly;
  final bool autofocus;
  final Color? fillColor;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final int? minLength;
  final int? maxLength;
  final Widget? suffix;
  final int? minLines;
  final int? maxLines;
  final bool enableInteractiveSelection;
  final bool autocorrect;
  final bool enableSuggestions;
  final Color? borderColor;
  final bool obscureText;

  const CustomTextField({
    super.key,
    this.controller,
    this.title,
    required this.hintText,
    this.showLeadingIcon = false,
    this.leadingIcon,
    this.showTrailingIcon = false,
    this.trailingIcon,
    this.validate = true,
    this.isRequired = false,
    this.capitalization = TextCapitalization.none,
    this.isOnlyNumber = false,
    this.isOnlyText = false,
    this.isPhone = false,
    this.isEmail = false,
    this.isPincode = false,
    this.isPan = false,
    this.isGst = false,
    this.isUpperCaseAlphanumeric = false,
    this.isUpperCase = false,
    this.isNumberWithSlash = false,
    this.readOnly = false,
    this.autofocus = false,
    this.fillColor,
    this.onTap,
    this.onChanged,
    this.focusNode,
    this.minLength,
    this.maxLength,
    this.suffix,
    this.minLines,
    this.maxLines,
    this.enableInteractiveSelection = true,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.borderColor,
    this.obscureText = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    TextInputType keyboardType = TextInputType.text;
    List<TextInputFormatter> formatters = [];

    if (capitalization == TextCapitalization.words) {
      formatters.add(CapitalizeWordsFormatter());
    } else if (capitalization == TextCapitalization.sentences) {
      formatters.add(CapitalizeSentencesFormatter());
    }

    if (isOnlyNumber) {
      keyboardType = TextInputType.number;
      formatters.add(FilteringTextInputFormatter.digitsOnly);
    } else if (isPhone) {
      keyboardType = TextInputType.phone;
      formatters.add(FilteringTextInputFormatter.digitsOnly);
    } else if (isEmail) {
      keyboardType = TextInputType.emailAddress;
      // Emails are always lowercase: typed, pasted or autocapitalized input is lowered.
      formatters.add(LowercaseFormatter());
    } else if (isPincode) {
      keyboardType = TextInputType.number;
      formatters.add(FilteringTextInputFormatter.digitsOnly);
    } else if (isOnlyText) {
      formatters.add(FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z\s]')));
    } else if (isUpperCaseAlphanumeric) {
      formatters.add(FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')));
      formatters.add(UppercaseFormatter());
    } else if (isUpperCase) {
      formatters.add(UppercaseFormatter());
    } else if (isNumberWithSlash) {
      keyboardType = TextInputType.number;
      formatters.add(FilteringTextInputFormatter.allow(RegExp(r'[0-9/]')));
    }

    if (minLines != null || (maxLines != null && maxLines != 1)) {
      if (keyboardType == TextInputType.text) {
        keyboardType = TextInputType.multiline;
      }
    }

    if (isPan) {
      formatters.add(FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')));
      formatters.add(UppercaseFormatter());
      formatters.add(LengthLimitingTextInputFormatter(10));
    }
    if (isGst) {
      formatters.add(FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')));
      formatters.add(UppercaseFormatter());
      formatters.add(LengthLimitingTextInputFormatter(15));
    }
    if (isPhone) {
      formatters.add(LengthLimitingTextInputFormatter(10));
    }
    if (isPincode) {
      formatters.add(LengthLimitingTextInputFormatter(6));
    }
    if (maxLength != null) {
      formatters.add(LengthLimitingTextInputFormatter(maxLength!));
    }

    // Wrap the TextFormField in a fixed-height SizedBox + Stack so that the error text
    // (which is invisible) can overflow downwards without shrinking the input field's border box.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null) ...[
          RichText(
            text: TextSpan(
              text: title!,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
              children: [
                if (isRequired)
                  const TextSpan(
                    text: ' *',
                    style: TextStyle(color: Colors.red),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
        ],
        minLines != null || maxLines != null
            ? TextFormField(
                selectAllOnFocus: false,
                controller: controller,
                focusNode: focusNode,
                readOnly: readOnly,
                autofocus: autofocus,
                enableInteractiveSelection: enableInteractiveSelection,
                onTap: onTap,
                onChanged: onChanged,
                keyboardType: keyboardType,
                textInputAction: (minLines != null || maxLines != null)
                    ? TextInputAction.newline
                    : null,
                inputFormatters: formatters,
                textCapitalization: isEmail
                    ? TextCapitalization.none
                    : capitalization,
                autocorrect: isEmail ? false : autocorrect,
                enableSuggestions: isEmail ? false : enableSuggestions,
                obscureText: obscureText,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: (readOnly && onTap == null)
                      ? colorScheme.onSurface.withValues(alpha: 0.5)
                      : null,
                ),
                cursorColor: colorScheme.primary,
                textAlignVertical: TextAlignVertical.top,
                minLines: minLines,
                maxLines: maxLines,
                validator: validate
                    ? (value) {
                        if (isRequired && (value == null || value.isEmpty)) {
                          return ''; // Trigger error state but don't show text
                        }
                        if (isPhone && value != null && value.isNotEmpty) {
                          if (value.length != 10) {
                            return ''; // Require exactly 10 digits
                          }
                        }
                        if (isEmail && value != null && value.isNotEmpty) {
                          final emailRegex = RegExp(
                            r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
                          );
                          if (!emailRegex.hasMatch(value)) {
                            return ''; // Invalid email format
                          }
                        }
                        if (isPincode && value != null && value.isNotEmpty) {
                          if (value.length != 6) {
                            return ''; // Require exactly 6 digits
                          }
                        }
                        if (isPan && value != null && value.isNotEmpty) {
                          if (value.length != 10) {
                            return ''; // Require exactly 10 chars
                          }
                        }
                        if (isGst && value != null && value.isNotEmpty) {
                          if (value.length != 15) {
                            return ''; // Require exactly 15 chars
                          }
                        }
                        if (isUpperCaseAlphanumeric &&
                            value != null &&
                            value.isNotEmpty) {
                          if (minLength != null && value.length < minLength!) {
                            return '';
                          }
                          if (maxLength != null && value.length > maxLength!) {
                            return '';
                          }
                        }
                        if (minLength != null &&
                            value != null &&
                            value.isNotEmpty) {
                          if (value.length < minLength!) {
                            return '';
                          }
                        }
                        if (maxLength != null &&
                            value != null &&
                            value.isNotEmpty) {
                          if (value.length > maxLength!) {
                            return '';
                          }
                        }
                        return null;
                      }
                    : null,
                decoration: InputDecoration(
                  isDense: minLines == null && maxLines == null,
                  filled: true,
                  fillColor:
                      fillColor ?? colorScheme.outline.withValues(alpha: 0.8),
                  hintText: hintText,
                  hintStyle: TextStyle(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                  border: borderColor != null
                      ? OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: borderColor!),
                        )
                      : null,
                  enabledBorder: borderColor != null
                      ? OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: borderColor!),
                        )
                      : null,
                  focusedBorder: borderColor != null
                      ? OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: borderColor!),
                        )
                      : null,
                  prefixIcon: showLeadingIcon && leadingIcon != null
                      ? Padding(
                          padding: const EdgeInsets.only(left: 12, right: 8),
                          child: Icon(
                            leadingIcon,
                            color: colorScheme.onSurface.withValues(alpha: 0.6),
                            size: 18,
                          ),
                        )
                      : null,
                  prefixIconConstraints: const BoxConstraints(
                    minHeight: 35,
                    maxHeight: 35,
                  ),
                  suffixIcon:
                      suffix ??
                      (showTrailingIcon && trailingIcon != null
                          ? Padding(
                              padding: const EdgeInsets.only(
                                left: 8,
                                right: 12,
                              ),
                              child: Icon(
                                trailingIcon,
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                                size: 18,
                              ),
                            )
                          : null),
                  suffixIconConstraints: const BoxConstraints(
                    minHeight: 35,
                    maxHeight: 35,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  errorStyle: const TextStyle(
                    height: 0,
                    fontSize: 0,
                    color: Colors.transparent,
                  ),
                  errorBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Colors.red, width: 1),
                  ),
                  focusedErrorBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Colors.red, width: 1),
                  ),
                ),
              )
            : SizedBox(
                height: AppBreakpoints.isCompact(context) ? 40 : 35,
                child: MouseRegion(
                  cursor: (readOnly && onTap != null)
                      ? SystemMouseCursors.click
                      : SystemMouseCursors.text,
                  child: TextFormField(
                    selectAllOnFocus: false,
                    controller: controller,
                    focusNode: focusNode,
                    readOnly: readOnly,
                    autofocus: autofocus,
                    enableInteractiveSelection: enableInteractiveSelection,
                    onTap: onTap,
                    onChanged: onChanged,
                    keyboardType: keyboardType,
                    inputFormatters: formatters,
                    textCapitalization: isEmail
                        ? TextCapitalization.none
                        : capitalization,
                    autocorrect: isEmail ? false : autocorrect,
                    enableSuggestions: isEmail ? false : enableSuggestions,
                    obscureText: obscureText,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: (readOnly && onTap == null)
                          ? colorScheme.onSurface.withValues(alpha: 0.5)
                          : null,
                    ),
                    cursorColor: colorScheme.primary,
                    textAlignVertical: TextAlignVertical.center,
                    validator: validate
                        ? (value) {
                            if (isRequired &&
                                (value == null || value.isEmpty)) {
                              return '';
                            }
                            if (isPhone && value != null && value.isNotEmpty) {
                              if (value.length != 10) {
                                return '';
                              }
                            }
                            if (isEmail && value != null && value.isNotEmpty) {
                              final emailRegex = RegExp(
                                r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
                              );
                              if (!emailRegex.hasMatch(value)) {
                                return '';
                              }
                            }
                            if (isPincode &&
                                value != null &&
                                value.isNotEmpty) {
                              if (value.length != 6) {
                                return '';
                              }
                            }
                            if (isPan && value != null && value.isNotEmpty) {
                              if (value.length != 10) {
                                return '';
                              }
                            }
                            if (isGst && value != null && value.isNotEmpty) {
                              if (value.length != 15) {
                                return '';
                              }
                            }
                            if (isUpperCaseAlphanumeric &&
                                value != null &&
                                value.isNotEmpty) {
                              if (minLength != null &&
                                  value.length < minLength!) {
                                return '';
                              }
                              if (maxLength != null &&
                                  value.length > maxLength!) {
                                return '';
                              }
                            }
                            if (minLength != null &&
                                value != null &&
                                value.isNotEmpty) {
                              if (value.length < minLength!) {
                                return '';
                              }
                            }
                            if (maxLength != null &&
                                value != null &&
                                value.isNotEmpty) {
                              if (value.length > maxLength!) {
                                return '';
                              }
                            }
                            return null;
                          }
                        : null,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor:
                          fillColor ??
                          colorScheme.outline.withValues(alpha: 0.8),
                      hintText: hintText,
                      hintStyle: TextStyle(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                      ),
                      border: borderColor != null
                          ? OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: borderColor!),
                            )
                          : null,
                      enabledBorder: borderColor != null
                          ? OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: borderColor!),
                            )
                          : null,
                      focusedBorder: borderColor != null
                          ? OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: borderColor!),
                            )
                          : null,
                      prefixIcon: showLeadingIcon && leadingIcon != null
                          ? Padding(
                              padding: const EdgeInsets.only(
                                left: 12,
                                right: 8,
                              ),
                              child: Icon(
                                leadingIcon,
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                                size: 18,
                              ),
                            )
                          : null,
                      prefixIconConstraints: const BoxConstraints(
                        minHeight: 35,
                        maxHeight: 35,
                      ),
                      suffixIcon:
                          suffix ??
                          (showTrailingIcon && trailingIcon != null
                              ? Padding(
                                  padding: const EdgeInsets.only(
                                    left: 8,
                                    right: 12,
                                  ),
                                  child: Icon(
                                    trailingIcon,
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.6,
                                    ),
                                    size: 18,
                                  ),
                                )
                              : null),
                      suffixIconConstraints: const BoxConstraints(
                        minHeight: 35,
                        maxHeight: 35,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      errorStyle: const TextStyle(
                        height: 0,
                        fontSize: 0,
                        color: Colors.transparent,
                      ),
                      errorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(
                          color: Colors.red,
                          width: 1,
                        ),
                      ),
                      focusedErrorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(
                          color: Colors.red,
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ],
    );
  }
}

class CapitalizeWordsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return newValue;
    }

    final String text = newValue.text;
    final List<String> words = text.split(' ');
    final List<String> capitalizedWords = words.map((word) {
      if (word.isEmpty) return word;
      return word[0].toUpperCase() + word.substring(1);
    }).toList();

    final String resultText = capitalizedWords.join(' ');

    return newValue.copyWith(text: resultText, selection: newValue.selection);
  }
}

class LowercaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return newValue;
    }

    final String resultText = newValue.text.toLowerCase();
    // Lowercasing can change the length of rare Unicode characters; keep the
    // cursor valid in that case instead of reusing the old selection.
    final TextSelection selection = resultText.length == newValue.text.length
        ? newValue.selection
        : TextSelection.collapsed(offset: resultText.length);

    return newValue.copyWith(text: resultText, selection: selection);
  }
}

class UppercaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return newValue;
    }

    final String resultText = newValue.text.toUpperCase();

    return newValue.copyWith(text: resultText, selection: newValue.selection);
  }
}

class CapitalizeSentencesFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return newValue;
    }

    final String text = newValue.text;
    final StringBuffer result = StringBuffer();
    bool capitalizeNext = true;

    for (int i = 0; i < text.length; i++) {
      final String char = text[i];
      if (capitalizeNext && RegExp(r'[a-z]').hasMatch(char)) {
        result.write(char.toUpperCase());
        capitalizeNext = false;
      } else {
        result.write(char);
        if (char == '.' || char == '!' || char == '?') {
          capitalizeNext = true;
        } else if (char.trim().isNotEmpty && capitalizeNext) {
          capitalizeNext = false;
        }
      }
    }

    return newValue.copyWith(
      text: result.toString(),
      selection: newValue.selection,
    );
  }
}
