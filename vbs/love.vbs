' ============================================================================
' Pocket Ledger Workbook
' A compact collection of numeric, text, table, calendar and checksum helpers.
' The definitions below are dependency-free so that the file can be copied
' between machines without registration or installation.
' ============================================================================

Option Explicit ' Require every local variable to be declared explicitly.

' ----------------------------------------------------------------------------
' Workbook constants
' ----------------------------------------------------------------------------
Const TOOLSET_TITLE = "Pocket Ledger Workbook" ' Human-readable name for summaries.
Const TOOLSET_EDITION = 6 ' Small edition marker used by archive notes.
Const PAD_DEFAULT = 8 ' Default width for fixed-width preview columns.
Const HASH_MODULUS = 1000003 ' Prime modulus for the rolling text sample hash.
Const HASH_BASE_LIMIT = 251 ' Largest multiplier accepted by the sample hash.
Const HASH_BASE_FLOOR = 3 ' Smallest multiplier accepted by the sample hash.
Const WEEK_LENGTH = 7 ' Number of named days in the local week table.
Const MAX_GRID_ROWS = 24 ' Soft ceiling for sample grid builders.
Const MAX_GRID_COLS = 24 ' Soft ceiling for sample grid builders.
Const TOKEN_MASK = 90 ' Mask byte for the calibration mark table.
Const TOKEN_STRIDE = 7 ' Lane spacing used by the calibration reader.

' ============================================================================
' Section 1: Scalar helpers
' These routines keep ordinary workbook arithmetic in a predictable range.
' ============================================================================

' Returns nValue limited to the inclusive range nLower through nUpper.
Function ClampInteger(ByVal nValue, ByVal nLower, ByVal nUpper)
    Dim nSwap ' Temporary holder used when the bounds arrive reversed.
    If nLower > nUpper Then ' Detect an inverted pair before clamping.
        nSwap = nLower ' Save the larger bound for the swap.
        nLower = nUpper ' Move the smaller bound into the lower slot.
        nUpper = nSwap ' Put the saved bound into the upper slot.
    End If ' Finish the bound normalization.
    If nValue < nLower Then ' Check the lower edge of the range.
        ClampInteger = nLower ' Return the lower bound for undersized input.
    ElseIf nValue > nUpper Then ' Check the upper edge of the range.
        ClampInteger = nUpper ' Return the upper bound for oversized input.
    Else ' The original value is already inside the requested interval.
        ClampInteger = nValue ' Return the input unchanged.
    End If ' Finish the three-way range test.
End Function ' ClampInteger

' Returns the magnitude of a whole number without changing positive values.
Function AbsoluteLong(ByVal nValue)
    If nValue < 0 Then ' Test whether a sign adjustment is needed.
        AbsoluteLong = -nValue ' Flip the sign for negative input.
    Else ' Zero and positive values already have the desired sign.
        AbsoluteLong = nValue ' Return the original value.
    End If ' Finish the sign test.
End Function ' AbsoluteLong

' Reports whether a whole number leaves no remainder when divided by two.
Function IsEvenInteger(ByVal nValue)
    IsEvenInteger = ((nValue Mod 2) = 0) ' Compare the remainder with zero.
End Function ' IsEvenInteger

' Adds the individual base-ten digits of a whole number.
Function SumDecimalDigits(ByVal nValue)
    Dim nWork ' Remaining part of the number that still needs inspection.
    Dim nTotal ' Running sum of the extracted digits.
    nWork = AbsoluteLong(nValue) ' Work with the unsigned form of the input.
    nTotal = 0 ' Start the accumulator at zero.
    Do While nWork > 0 ' Keep extracting digits until none remain.
        nTotal = nTotal + (nWork Mod 10) ' Add the current least-significant digit.
        nWork = nWork \ 10 ' Remove that digit with integer division.
    Loop ' Return to the digit-extraction test.
    SumDecimalDigits = nTotal ' Return the completed digit sum.
End Function ' SumDecimalDigits

' Reverses the order of the decimal digits of a signed whole number.
Function ReverseDecimalDigits(ByVal nValue)
    Dim nWork ' Magnitude still being consumed from the right.
    Dim nBuilt ' Number assembled with the digits in reverse order.
    nWork = AbsoluteLong(nValue) ' Strip the sign before reversing the digits.
    nBuilt = 0 ' Start with an empty accumulator.
    Do While nWork > 0 ' Continue until every decimal digit was consumed.
        nBuilt = nBuilt * 10 + (nWork Mod 10) ' Append the next extracted digit.
        nWork = nWork \ 10 ' Drop the digit that was just appended.
    Loop ' Continue with the shortened number.
    If nValue < 0 Then ' Restore the original sign when necessary.
        nBuilt = -nBuilt ' Negate the reversed magnitude.
    End If ' Finish the sign restoration.
    ReverseDecimalDigits = nBuilt ' Return the reversed value.
End Function ' ReverseDecimalDigits

' Computes the greatest common divisor of two whole numbers by Euclid's method.
Function GreatestCommonDivisor(ByVal nLeft, ByVal nRight)
    Dim nA ' First working remainder.
    Dim nB ' Second working remainder.
    Dim nTemp ' Holding slot for rotating the two remainders.
    nA = AbsoluteLong(nLeft) ' Use magnitudes so the loop only sees non-negative values.
    nB = AbsoluteLong(nRight) ' Normalize the second input in the same way.
    Do While nB <> 0 ' Iterate until the second remainder becomes zero.
        nTemp = nB ' Preserve the current second remainder.
        nB = nA Mod nB ' Replace it with the division remainder.
        nA = nTemp ' Advance the previous remainder into the first slot.
    Loop ' Repeat the Euclidean step.
    GreatestCommonDivisor = nA ' The last nonzero remainder is the answer.
End Function ' GreatestCommonDivisor

' Computes the least common multiple of two whole numbers using their gcd.
Function LeastCommonMultiple(ByVal nLeft, ByVal nRight)
    Dim nDivisor ' Shared factor returned by GreatestCommonDivisor.
    If nLeft = 0 Or nRight = 0 Then ' A zero operand makes the multiple zero.
        LeastCommonMultiple = 0 ' Report the conventional zero result.
        Exit Function ' Skip the division below.
    End If ' Finish the zero check.
    nDivisor = GreatestCommonDivisor(nLeft, nRight) ' Find the shared factor.
    LeastCommonMultiple = AbsoluteLong((nLeft \ nDivisor) * nRight) ' Divide first to reduce overflow risk.
End Function ' LeastCommonMultiple

' Returns the triangular number associated with the supplied position.
Function TriangularNumber(ByVal nValue)
    Dim nMagnitude ' Unsigned position used for the multiplication.
    nMagnitude = AbsoluteLong(nValue) ' Avoid sign complications in the product.
    TriangularNumber = (nMagnitude * (nMagnitude + 1)) \ 2 ' Apply the triangular formula.
    If nValue < 0 Then ' Preserve an optional negative orientation.
        TriangularNumber = -TriangularNumber ' Mirror the result for negative input.
    End If ' Finish the orientation check.
End Function ' TriangularNumber

' Folds any signed value into the inclusive interval nLower through nUpper.
Function FoldIntoRange(ByVal nValue, ByVal nLower, ByVal nUpper)
    Dim nSpan ' Number of integers present in the target interval.
    Dim nRemainder ' Raw VBScript remainder before normalization.
    If nUpper < nLower Then ' Reject an interval whose endpoints are inverted.
        FoldIntoRange = nLower ' Fall back to the supplied lower endpoint.
        Exit Function ' Do not attempt a modulo by a non-positive span.
    End If ' Finish the interval check.
    nSpan = nUpper - nLower + 1 ' Count the inclusive slots in the interval.
    If nSpan <= 0 Then ' Guard against an unusable span from extreme bounds.
        FoldIntoRange = nLower ' Return a harmless endpoint value.
        Exit Function ' Stop before performing the modulo.
    End If ' Finish the span guard.
    nRemainder = nValue Mod nSpan ' Reduce the input to a signed remainder.
    If nRemainder < 0 Then ' Convert a negative remainder into a positive offset.
        nRemainder = nRemainder + nSpan ' Shift the remainder by one full span.
    End If ' Finish the remainder normalization.
    FoldIntoRange = nLower + nRemainder ' Place the offset at the requested lower bound.
End Function ' FoldIntoRange

' Raises a whole-number base to a non-negative whole-number exponent.
Function IntegerPower(ByVal nBase, ByVal nExponent)
    Dim nResult ' Accumulated product collected so far.
    Dim nFactor ' Current squared factor in the binary exponentiation.
    Dim nRemaining ' Unprocessed portion of the exponent.
    If nExponent < 0 Then ' Negative exponents are outside this integer helper.
        IntegerPower = 0 ' Use zero as a sentinel for unsupported input.
        Exit Function ' Stop before entering the loop.
    End If ' Finish the exponent guard.
    nResult = 1 ' The empty product is one.
    nFactor = nBase ' Begin with the original base.
    nRemaining = nExponent ' Copy the exponent into a working variable.
    Do While nRemaining > 0 ' Process one binary exponent bit per iteration.
        If (nRemaining Mod 2) = 1 Then ' Check whether the low bit is set.
            nResult = nResult * nFactor ' Fold the current factor into the product.
        End If ' Finish the low-bit branch.
        nRemaining = nRemaining \ 2 ' Shift the exponent right by one bit.
        If nRemaining > 0 Then ' The final squaring is unnecessary.
            nFactor = nFactor * nFactor ' Square the factor for the next bit.
        End If ' Finish the conditional squaring.
    Loop ' Continue until every bit of the exponent was handled.
    IntegerPower = nResult ' Return the accumulated power.
End Function ' IntegerPower

' ============================================================================
' Section 2: Text helpers
' Small formatting routines used by the preview rows and label builders.
' ============================================================================

' Builds a string by repeating the first character of sGlyph nCount times.
Function RepeatGlyph(ByVal sGlyph, ByVal nCount)
    If nCount <= 0 Or Len(sGlyph) = 0 Then ' Handle empty requests and empty fillers.
        RepeatGlyph = "" ' An empty pattern expands to an empty string.
    Else ' A positive count and a usable glyph allow expansion.
        RepeatGlyph = String(nCount, Left(sGlyph, 1)) ' Let VBScript repeat the first character.
    End If ' Finish the empty-input check.
End Function ' RepeatGlyph

' Pads the left side of sText until it reaches the requested display width.
Function PadTextLeft(ByVal sText, ByVal nWidth, ByVal sFill)
    Dim sPattern ' Single-character fill pattern that can be repeated.
    If Len(sFill) = 0 Then ' Substitute a neutral default for an empty filler.
        sFill = "0" ' Zeroes are the conventional numeric column filler.
    End If ' Finish the empty-filler check.
    If nWidth <= Len(sText) Then ' No padding is needed when the text is wide enough.
        PadTextLeft = sText ' Return the original text untouched.
    Else ' Add fill characters to the left of the original text.
        sPattern = Left(sFill, 1) ' Keep only the first fill character.
        PadTextLeft = RepeatGlyph(sPattern, nWidth - Len(sText)) & sText ' Prepend the required number of fillers.
    End If ' Finish the width test.
End Function ' PadTextLeft

' Pads the right side of sText until it reaches the requested display width.
Function PadTextRight(ByVal sText, ByVal nWidth, ByVal sFill)
    Dim sPattern ' Single-character pattern used for the trailing fillers.
    If Len(sFill) = 0 Then ' Replace an empty filler with a neutral character.
        sFill = " " ' Spaces keep right-padded text visually unobtrusive.
    End If ' Finish the empty-filler check.
    If nWidth <= Len(sText) Then ' Skip padding when the source already fits.
        PadTextRight = sText ' Return the original text without changes.
    Else ' Append the missing number of fill characters.
        sPattern = Left(sFill, 1) ' Reduce the pattern to one usable character.
        PadTextRight = sText & RepeatGlyph(sPattern, nWidth - Len(sText)) ' Place the fillers after the source text.
    End If ' Finish the width test.
End Function ' PadTextRight

' Counts non-overlapping occurrences of sNeedle inside sText.
Function CountTextRune(ByVal sText, ByVal sNeedle)
    Dim nPosition ' One-based cursor into sText.
    Dim nOccurrences ' Number of matches discovered so far.
    nPosition = 1 ' Begin at the first character of the source text.
    nOccurrences = 0 ' Start the match counter at zero.
    If Len(sNeedle) = 0 Then ' An empty needle would make the scan ambiguous.
        CountTextRune = 0 ' Report no matches for this guard case.
        Exit Function ' Avoid entering an endless InStr loop.
    End If ' Finish the empty-needle guard.
    Do ' Search repeatedly until InStr reports exhaustion.
        nPosition = InStr(nPosition, sText, sNeedle, 0) ' Locate the next binary match.
        If nPosition = 0 Then ' Zero signals that no further match exists.
            Exit Do ' Stop scanning the source text.
        End If ' Finish the exhaustion test.
        nOccurrences = nOccurrences + 1 ' Record the match at the current cursor.
        nPosition = nPosition + Len(sNeedle) ' Advance beyond the matched run.
    Loop ' Repeat the search from the advanced cursor.
    CountTextRune = nOccurrences ' Return the accumulated match count.
End Function ' CountTextRune

' Tests whether sText consists solely of one or more ASCII digits.
Function IsAsciiDigitText(ByVal sText)
    Dim i ' One-based character index in the candidate text.
    Dim nCode ' Numeric Unicode value of the inspected character.
    If Len(sText) = 0 Then ' An empty string contains no digits.
        IsAsciiDigitText = False ' Reject the empty candidate.
        Exit Function ' Skip the character loop.
    End If ' Finish the empty-string check.
    For i = 1 To Len(sText) ' Inspect each character position from left to right.
        nCode = AscW(Mid(sText, i, 1)) ' Read the numeric code for the current character.
        If nCode < 48 Or nCode > 57 Then ' ASCII digits occupy codes 48 through 57.
            IsAsciiDigitText = False ' Reject the whole string as soon as one character fails.
            Exit Function ' Stop checking the remaining characters.
        End If ' Finish the range test for the current character.
    Next ' Move to the following character.
    IsAsciiDigitText = True ' Every inspected code was a decimal digit.
End Function ' IsAsciiDigitText

' Swaps the case of Latin letters while leaving all other characters alone.
Function ToggleAsciiCase(ByVal sText)
    Dim i ' One-based source cursor.
    Dim nCode ' Code point of the current source character.
    Dim sResult ' Output text accumulated so far.
    sResult = "" ' Begin with an empty output buffer.
    For i = 1 To Len(sText) ' Walk the input one UTF-16 character at a time.
        nCode = AscW(Mid(sText, i, 1)) ' Read the current character code.
        If nCode >= 65 And nCode <= 90 Then ' Recognize uppercase Latin ASCII letters.
            sResult = sResult & ChrW(nCode + 32) ' Shift the letter into lowercase range.
        ElseIf nCode >= 97 And nCode <= 122 Then ' Recognize lowercase Latin ASCII letters.
            sResult = sResult & ChrW(nCode - 32) ' Shift the letter into uppercase range.
        Else ' Keep punctuation, digits and non-Latin characters unchanged.
            sResult = sResult & ChrW(nCode) ' Copy the current character verbatim.
        End If ' Finish the character classification.
    Next ' Advance to the next source position.
    ToggleAsciiCase = sResult ' Return the completed case-toggled text.
End Function ' ToggleAsciiCase

' Collapses runs of ordinary spaces into single spaces and trims the ends.
Function NormalizeSpaces(ByVal sText)
    Dim sWorking ' Trimmed copy that is shortened during replacement.
    sWorking = Trim(sText) ' Remove leading and trailing whitespace first.
    Do While InStr(sWorking, "  ") > 0 ' Look for any adjacent pair of spaces.
        sWorking = Replace(sWorking, "  ", " ") ' Halve each run once per pass.
    Loop ' Repeat until no adjacent pair remains.
    NormalizeSpaces = sWorking ' Return the compacted text.
End Function ' NormalizeSpaces

' Shortens long text and appends an ellipsis while respecting a width limit.
Function EllipsizeText(ByVal sText, ByVal nLimit)
    If nLimit < 0 Then ' Negative widths are not meaningful for display.
        EllipsizeText = "" ' Return an empty marker for invalid input.
        Exit Function ' Skip the remaining branches.
    End If ' Finish the negative-width guard.
    If Len(sText) <= nLimit Then ' Return the source untouched when it already fits.
        EllipsizeText = sText ' No shortening is needed.
        Exit Function ' Finish early with the original value.
    End If ' End the fit test.
    If nLimit <= 3 Then ' Three dots already consume the entire tiny width.
        EllipsizeText = Left(sText, nLimit) ' Truncate without adding an ellipsis.
    Else ' There is room for both a prefix and the three-dot marker.
        EllipsizeText = Left(sText, nLimit - 3) & "..." ' Reserve three positions for the marker.
    End If ' Finish the small-width test.
End Function ' EllipsizeText

' Appends the conventional English ordinals suffix to a whole number.
Function FormatOrdinalNumber(ByVal nValue)
    Dim nMagnitude ' Absolute value used for the last-two-digit checks.
    Dim nTens ' Tens digit used for the eleven-to-thirteen exception.
    Dim nUnits ' Units digit used for the ordinary suffix cases.
    Dim sSuffix ' Suffix selected by the rules below.
    nMagnitude = AbsoluteLong(nValue) ' Normalize the sign before reading digits.
    nTens = (nMagnitude \ 10) Mod 10 ' Isolate the tens digit.
    nUnits = nMagnitude Mod 10 ' Isolate the units digit.
    If nTens = 1 Then ' The teen numbers all take the th suffix.
        sSuffix = "th" ' Handle eleventh through thirteenth uniformly.
    Else ' Use the regular units-digit table below.
        Select Case nUnits ' Choose a suffix from the final digit.
            Case 1 ' Numbers ending in one take st unless they are teens.
                sSuffix = "st" ' Select the first-place suffix.
            Case 2 ' Numbers ending in two take nd unless they are teens.
                sSuffix = "nd" ' Select the second-place suffix.
            Case 3 ' Numbers ending in three take rd unless they are teens.
                sSuffix = "rd" ' Select the third-place suffix.
            Case Else ' Every other units digit takes the ordinary suffix.
                sSuffix = "th" ' Select the default ordinal suffix.
        End Select ' Finish the units-digit lookup.
    End If ' Finish the teen exception.
    FormatOrdinalNumber = CStr(nValue) & sSuffix ' Join the number and its suffix.
End Function ' FormatOrdinalNumber

' Builds a short abbreviation from the first letter of each word in sText.
Function InitialsFromText(ByVal sText)
    Dim sClean ' Space-normalized version of the supplied phrase.
    Dim aWords ' Words obtained by splitting on the single separating spaces.
    Dim i ' One-based word index inside the array.
    Dim sInitials ' Accumulated uppercase initials.
    sClean = NormalizeSpaces(sText) ' Bring the phrase into a predictable shape first.
    If Len(sClean) = 0 Then ' A blank phrase has no initials to report.
        InitialsFromText = "" ' Return an empty abbreviation.
        Exit Function ' Skip the split operation.
    End If ' Finish the blank-phrase guard.
    aWords = Split(sClean, " ") ' Split on the spaces left after normalization.
    sInitials = "" ' Begin building the abbreviation.
    For i = LBound(aWords) To UBound(aWords) ' Process each word in source order.
        If Len(aWords(i)) > 0 Then ' Defensive check against an unexpected empty word.
            sInitials = sInitials & UCase(Left(aWords(i), 1)) ' Append the uppercase first letter.
        End If ' Finish the empty-word check.
    Next ' Continue with the next word.
    InitialsFromText = sInitials ' Return the finished abbreviation.
End Function ' InitialsFromText

' ============================================================================
' Section 3: Array helpers
' These routines operate on ordinary VBScript arrays of numeric values.
' ============================================================================

' Adds every numeric element in a VBScript array and returns the total.
Function SumIntegerArray(ByRef arrValues)
    Dim nLower ' Lower bound of the supplied array.
    Dim nUpper ' Upper bound of the supplied array.
    Dim i ' Current array index.
    Dim nTotal ' Running sum of all visited elements.
    If Not IsArray(arrValues) Then ' Reject values that are not arrays.
        SumIntegerArray = 0 ' Return a neutral total for invalid input.
        Exit Function ' Skip the loop.
    End If ' Finish the array test.
    nLower = LBound(arrValues) ' Read the first valid index.
    nUpper = UBound(arrValues) ' Read the last valid index.
    If nUpper < nLower Then ' Empty arrays report an upper bound below the lower bound.
        SumIntegerArray = 0 ' An empty array contributes a zero sum.
        Exit Function ' Skip the loop.
    End If ' Finish the empty-array guard.
    nTotal = 0 ' Initialize the accumulator.
    For i = nLower To nUpper ' Walk the complete inclusive index range.
        nTotal = nTotal + CLng(arrValues(i)) ' Convert and add the current element.
    Next ' Advance to the next element.
    SumIntegerArray = nTotal ' Return the accumulated total.
End Function ' SumIntegerArray

' Returns the largest numeric element in a non-empty VBScript array.
Function LargestInteger(ByRef arrValues)
    Dim nLower ' First valid index in the supplied array.
    Dim nUpper ' Last valid index in the supplied array.
    Dim i ' Cursor used to visit the remaining elements.
    Dim nBest ' Largest value encountered so far.
    If Not IsArray(arrValues) Then ' Guard against a non-array argument.
        LargestInteger = 0 ' Return a neutral value for invalid input.
        Exit Function ' Skip the search.
    End If ' Finish the array test.
    nLower = LBound(arrValues) ' Locate the beginning of the range.
    nUpper = UBound(arrValues) ' Locate the end of the range.
    If nUpper < nLower Then ' Check whether the array contains any slots.
        LargestInteger = 0 ' Define an empty array to have the neutral maximum.
        Exit Function ' Skip the search.
    End If ' Finish the empty-array guard.
    nBest = CDbl(arrValues(nLower)) ' Start with the first element as the provisional maximum.
    For i = nLower + 1 To nUpper ' Examine all elements after the first one.
        If CDbl(arrValues(i)) > nBest Then ' Check whether this element beats the current maximum.
            nBest = CDbl(arrValues(i)) ' Adopt the new maximum.
        End If ' Finish the comparison.
    Next ' Advance to the next candidate.
    LargestInteger = nBest ' Return the largest value found.
End Function ' LargestInteger

' Returns the smallest numeric element in a non-empty VBScript array.
Function SmallestInteger(ByRef arrValues)
    Dim nLower ' First valid index in the supplied array.
    Dim nUpper ' Last valid index in the supplied array.
    Dim i ' Cursor used to visit the remaining elements.
    Dim nBest ' Smallest value encountered so far.
    If Not IsArray(arrValues) Then ' Guard against a non-array argument.
        SmallestInteger = 0 ' Return a neutral value for invalid input.
        Exit Function ' Skip the search.
    End If ' Finish the array test.
    nLower = LBound(arrValues) ' Locate the beginning of the range.
    nUpper = UBound(arrValues) ' Locate the end of the range.
    If nUpper < nLower Then ' Check whether the array contains any slots.
        SmallestInteger = 0 ' Define an empty array to have the neutral minimum.
        Exit Function ' Skip the search.
    End If ' Finish the empty-array guard.
    nBest = CDbl(arrValues(nLower)) ' Start with the first element as the provisional minimum.
    For i = nLower + 1 To nUpper ' Examine all elements after the first one.
        If CDbl(arrValues(i)) < nBest Then ' Check whether this element beats the current minimum.
            nBest = CDbl(arrValues(i)) ' Adopt the new minimum.
        End If ' Finish the comparison.
    Next ' Advance to the next candidate.
    SmallestInteger = nBest ' Return the smallest value found.
End Function ' SmallestInteger

' Finds the first index at which nNeedle occurs in arrValues, or minus one.
Function IndexOfInteger(ByRef arrValues, ByVal nNeedle)
    Dim i ' Cursor that walks through the candidate array.
    IndexOfInteger = -1 ' Use minus one as the not-found sentinel.
    If Not IsArray(arrValues) Then ' Reject a non-array input.
        Exit Function ' Keep the not-found result.
    End If ' Finish the array type test.
    If UBound(arrValues) < LBound(arrValues) Then ' Treat an empty array as having no match.
        Exit Function ' Keep the not-found result.
    End If ' Finish the empty-array test.
    For i = LBound(arrValues) To UBound(arrValues) ' Inspect each element in order.
        If CLng(arrValues(i)) = CLng(nNeedle) Then ' Compare the current element to the target.
            IndexOfInteger = i ' Record the index of the first match.
            Exit Function ' Stop at the first occurrence.
        End If ' Finish the equality test.
    Next ' Continue the scan if no match was found.
End Function ' IndexOfInteger

' Sorts a numeric array in ascending order with an exchange sort.
Sub SortIntegerArray(ByRef arrValues)
    Dim nLower ' First valid index in the supplied array.
    Dim nUpper ' Last valid index in the supplied array.
    Dim i ' Left cursor for each exchange pass.
    Dim j ' Right cursor that visits the unsorted tail.
    Dim vTemp ' Holding slot used for swapping two elements.
    If Not IsArray(arrValues) Then ' Ignore non-array inputs quietly.
        Exit Sub ' Nothing can be sorted in this case.
    End If ' Finish the array test.
    nLower = LBound(arrValues) ' Read the starting index.
    nUpper = UBound(arrValues) ' Read the ending index.
    If nUpper - nLower < 1 Then ' A zero- or one-element array is already sorted.
        Exit Sub ' Skip the exchange passes.
    End If ' Finish the small-array guard.
    For i = nLower To nUpper - 1 ' Move the left boundary after every pass.
        For j = nLower To nUpper - (i - nLower) - 1 ' Visit every adjacent pair in the remaining region.
            If CDbl(arrValues(j)) > CDbl(arrValues(j + 1)) Then ' Check whether the pair is out of order.
                vTemp = arrValues(j) ' Save the left element before overwriting it.
                arrValues(j) = arrValues(j + 1) ' Move the smaller right element leftward.
                arrValues(j + 1) = vTemp ' Place the saved larger element on the right.
            End If ' Finish the out-of-order check.
        Next ' Move to the next adjacent pair.
    Next ' Start the next exchange pass.
End Sub ' SortIntegerArray

' Builds an array in which every slot contains the running sum up to that point.
Function PrefixSums(ByRef arrValues)
    Dim nLower ' Lower bound used to index the input.
    Dim nUpper ' Upper bound used to index the input.
    Dim nSize ' Number of elements in the resulting array.
    Dim i ' Offset into the result array.
    Dim nTotal ' Running total copied into the current output slot.
    Dim aResult() ' Output buffer sized to match the input.
    If Not IsArray(arrValues) Then ' Return an empty array for non-array input.
        PrefixSums = Array() ' Use the idiomatic empty VBScript array.
        Exit Function ' Skip allocation.
    End If ' Finish the array test.
    nLower = LBound(arrValues) ' Read the first input index.
    nUpper = UBound(arrValues) ' Read the last input index.
    If nUpper < nLower Then ' Handle the empty input array.
        PrefixSums = Array() ' Return an empty prefix list.
        Exit Function ' Skip allocation.
    End If ' Finish the empty-array guard.
    nSize = nUpper - nLower + 1 ' Compute the number of input elements.
    ReDim aResult(nSize - 1) ' Allocate a zero-based output array of the same length.
    nTotal = 0 ' Begin the running total at zero.
    For i = 0 To nSize - 1 ' Fill every output position in order.
        nTotal = nTotal + CDbl(arrValues(nLower + i)) ' Add the matching input value.
        aResult(i) = nTotal ' Store the prefix total for this position.
    Next ' Advance to the next output position.
    PrefixSums = aResult ' Return the newly filled array.
End Function ' PrefixSums

' Rotates a one-dimensional array to the right by nOffset slots.
Function RotateRightArray(ByRef arrValues, ByVal nOffset)
    Dim nLower ' Lower input bound.
    Dim nUpper ' Upper input bound.
    Dim nSize ' Element count required for the modulo arithmetic.
    Dim i ' Destination index inside the rotated copy.
    Dim nSource ' Source index corresponding to the current destination.
    Dim aResult() ' Rotated output array.
    If Not IsArray(arrValues) Then ' Reject a non-array input with an empty result.
        RotateRightArray = Array() ' Return the conventional empty array.
        Exit Function ' Skip rotation.
    End If ' Finish the array test.
    nLower = LBound(arrValues) ' Locate the input start.
    nUpper = UBound(arrValues) ' Locate the input end.
    If nUpper < nLower Then ' Handle an empty array.
        RotateRightArray = Array() ' An empty array rotates to itself.
        Exit Function ' Skip rotation.
    End If ' Finish the empty-array guard.
    nSize = nUpper - nLower + 1 ' Count elements before reducing the offset.
    nOffset = ((nOffset Mod nSize) + nSize) Mod nSize ' Normalize the offset to zero through size minus one.
    ReDim aResult(nSize - 1) ' Allocate the same number of result slots.
    For i = 0 To nSize - 1 ' Fill each zero-based output position.
        nSource = (i - nOffset + nSize) Mod nSize ' Work out which input element moves here.
        aResult(i) = arrValues(nLower + nSource) ' Copy that input element into the output.
    Next ' Continue with the next destination slot.
    RotateRightArray = aResult ' Return the rotated copy.
End Function ' RotateRightArray

' Joins the string form of every array element using the supplied delimiter.
Function JoinIntegerArray(ByRef arrValues, ByVal sDelimiter)
    Dim i ' Cursor through the source elements.
    Dim sResult ' Complete joined text accumulated so far.
    sResult = "" ' Begin with an empty output buffer.
    If Not IsArray(arrValues) Then ' Treat non-array input as an empty sequence.
        JoinIntegerArray = "" ' Return an empty joined string.
        Exit Function ' Skip the loop.
    End If ' Finish the array test.
    If UBound(arrValues) < LBound(arrValues) Then ' An empty array has nothing to join.
        JoinIntegerArray = "" ' Return an empty joined string.
        Exit Function ' Skip the loop.
    End If ' Finish the empty-array test.
    For i = LBound(arrValues) To UBound(arrValues) ' Visit every element in order.
        If i > LBound(arrValues) Then ' Place a delimiter before all but the first element.
            sResult = sResult & sDelimiter ' Append the requested separator.
        End If ' Finish the delimiter placement.
        sResult = sResult & CStr(arrValues(i)) ' Append the current element as text.
    Next ' Move to the next element.
    JoinIntegerArray = sResult ' Return the complete joined string.
End Function ' JoinIntegerArray

' ============================================================================
' Section 4: Calendar helpers
' Lightweight day-count utilities that avoid locale-specific labels.
' ============================================================================

' Reports whether nYear satisfies the Gregorian leap-year rules.
Function IsLeapYearNumber(ByVal nYear)
    If (nYear Mod 400) = 0 Then ' Years divisible by four hundred are leap years.
        IsLeapYearNumber = True ' Mark this century exception as a leap year.
    ElseIf (nYear Mod 100) = 0 Then ' Other century years are not leap years.
        IsLeapYearNumber = False ' Reject the non-four-hundred century case.
    ElseIf (nYear Mod 4) = 0 Then ' Ordinary years divisible by four are leap years.
        IsLeapYearNumber = True ' Mark the standard leap-year case.
    Else ' All remaining years are ordinary years.
        IsLeapYearNumber = False ' Report the non-leap result.
    End If ' Finish the Gregorian rules.
End Function ' IsLeapYearNumber

' Returns the number of days in the requested month and year.
Function MonthDayCount(ByVal nYear, ByVal nMonth)
    Select Case nMonth ' Classify the month by its length.
        Case 1, 3, 5, 7, 8, 10, 12 ' Months with thirty-one days.
            MonthDayCount = 31 ' Return the long-month count.
        Case 4, 6, 9, 11 ' Months with thirty days.
            MonthDayCount = 30 ' Return the short-month count.
        Case 2 ' February depends on the leap-year status.
            If IsLeapYearNumber(nYear) Then ' Test the leap-year rule for this year.
                MonthDayCount = 29 ' Leap-year February has twenty-nine days.
            Else ' Ordinary February has one fewer day.
                MonthDayCount = 28 ' Ordinary February has twenty-eight days.
            End If ' Finish the leap-year branch.
        Case Else ' Unknown month numbers have no defined length.
            MonthDayCount = 0 ' Return zero as an invalid-month sentinel.
    End Select ' Finish the month classification.
End Function ' MonthDayCount

' Returns a three-letter English label for a month number from one to twelve.
Function MonthShortName(ByVal nMonth)
    Dim aNames ' Table of labels in calendar order.
    aNames = Array("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec") ' Build the month lookup table.
    If nMonth >= 1 And nMonth <= 12 Then ' Check whether the number address a valid label.
        MonthShortName = aNames(nMonth - 1) ' Convert the one-based month to a zero-based index.
    Else ' Use a neutral placeholder for an invalid month.
        MonthShortName = "---" ' Report the unknown-month marker.
    End If ' Finish the validity check.
End Function ' MonthShortName

' Counts how many days in nYear occur before the supplied month and day.
Function DayOfYearNumber(ByVal nYear, ByVal nMonth, ByVal nDay)
    Dim nTotal ' Number of days accumulated from earlier months.
    Dim nIndex ' Loop counter for the months before nMonth.
    If nYear < 1 Then ' Reject years outside the supported calendar range.
        DayOfYearNumber = 0 ' Return an invalid-date sentinel.
        Exit Function ' Stop before reading month lengths.
    End If ' Finish the year guard.
    If nMonth < 1 Or nMonth > 12 Then ' Reject out-of-range month numbers.
        DayOfYearNumber = 0 ' Return an invalid-date sentinel.
        Exit Function ' Stop before reading month lengths.
    End If ' Finish the month guard.
    If nDay < 1 Or nDay > MonthDayCount(nYear, nMonth) Then ' Check the day against the month length.
        DayOfYearNumber = 0 ' Return an invalid-date sentinel.
        Exit Function ' Stop before accumulating days.
    End If ' Finish the day guard.
    nTotal = 0 ' Start counting before January.
    For nIndex = 1 To nMonth - 1 ' Sum the complete months before the requested month.
        nTotal = nTotal + MonthDayCount(nYear, nIndex) ' Add the length of the current earlier month.
    Next ' Move to the next earlier month.
    DayOfYearNumber = nTotal + nDay ' Add the requested day inside its own month.
End Function ' DayOfYearNumber

' Returns the Monday-based weekday number for a validated calendar date.
Function IsoWeekdayIndex(ByVal nYear, ByVal nMonth, ByVal nDay)
    If nYear < 1 Then ' Reject years outside the supported calendar range.
        IsoWeekdayIndex = 0 ' Return an invalid-date sentinel.
        Exit Function ' Stop before constructing a date value.
    End If ' Finish the year guard.
    If nMonth < 1 Or nMonth > 12 Then ' Reject out-of-range month numbers.
        IsoWeekdayIndex = 0 ' Return an invalid-date sentinel.
        Exit Function ' Stop before constructing a date value.
    End If ' Finish the month guard.
    If nDay < 1 Or nDay > MonthDayCount(nYear, nMonth) Then ' Check whether the day exists in that month.
        IsoWeekdayIndex = 0 ' Return an invalid-date sentinel.
        Exit Function ' Stop before querying the weekday function.
    End If ' Finish the day guard.
    IsoWeekdayIndex = Weekday(DateSerial(nYear, nMonth, nDay), 2) ' Ask VBScript for Monday-based weekday numbering.
End Function ' IsoWeekdayIndex

' Returns the calendar quarter that contains the supplied month number.
Function QuarterOfMonth(ByVal nMonth)
    If nMonth >= 1 And nMonth <= 12 Then ' Check whether the month is in the valid range.
        QuarterOfMonth = ((nMonth - 1) \ 3) + 1 ' Group three months per quarter.
    Else ' Use zero for an invalid month number.
        QuarterOfMonth = 0 ' Report the invalid-month sentinel.
    End If ' Finish the month validity check.
End Function ' QuarterOfMonth

' Maps a Monday-based weekday index from one through seven to a short label.
Function WeekdayShortName(ByVal nIndex)
    Dim aNames ' Labels ordered from Monday through Sunday.
    aNames = Array("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun") ' Build the weekday lookup table.
    If nIndex >= 1 And nIndex <= WEEK_LENGTH Then ' Check whether the index addresses a valid label.
        WeekdayShortName = aNames(nIndex - 1) ' Convert the one-based index to zero-based form.
    Else ' Use a neutral placeholder for an invalid index.
        WeekdayShortName = "---" ' Report the unknown-weekday marker.
    End If ' Finish the validity check.
End Function ' WeekdayShortName

' Returns the signed number of calendar days from the first date to the second.
Function DaysBetweenDates(ByVal nYearA, ByVal nMonthA, ByVal nDayA, ByVal nYearB, ByVal nMonthB, ByVal nDayB)
    Dim dFirst ' Earlier or source calendar value.
    Dim dSecond ' Later or destination calendar value.
    dFirst = DateSerial(nYearA, nMonthA, nDayA) ' Ask VBScript to normalize the first date parts.
    dSecond = DateSerial(nYearB, nMonthB, nDayB) ' Ask VBScript to normalize the second date parts.
    DaysBetweenDates = DateDiff("d", dFirst, dSecond) ' Count day boundaries between the two dates.
End Function ' DaysBetweenDates

' ============================================================================
' Section 5: Checksum and bit helpers
' Small deterministic fingerprints for sample rows and archive labels.
' ============================================================================

' Computes a bounded polynomial hash of sText using a caller-supplied base.
Function RollingTextHash(ByVal sText, ByVal nBase)
    Dim i ' One-based character cursor.
    Dim nAccumulator ' Hash value after each processed character.
    Dim nSafeBase ' Base restricted to the configured usable range.
    Dim nCode ' Numeric code of the current character.
    nSafeBase = ClampInteger(nBase, HASH_BASE_FLOOR, HASH_BASE_LIMIT) ' Keep the multiplier away from zero and large products.
    nAccumulator = 0 ' Begin with the neutral hash value.
    For i = 1 To Len(sText) ' Read the source from left to right.
        nCode = AscW(Mid(sText, i, 1)) ' Extract the code point of the current character.
        nAccumulator = (nAccumulator * nSafeBase + nCode) Mod HASH_MODULUS ' Fold the character into the bounded remainder.
    Next ' Advance to the next source character.
    RollingTextHash = nAccumulator ' Return the final remainder.
End Function ' RollingTextHash

' Computes a position-weighted decimal check digit for sText.
Function WeightedCheckDigit(ByVal sText)
    Dim i ' One-based character cursor.
    Dim nTotal ' Weighted sum kept reduced modulo ten.
    Dim nWeight ' Cycle of small weights applied to consecutive characters.
    Dim nCode ' Code point of the current character.
    nTotal = 0 ' Start with the neutral check value.
    For i = 1 To Len(sText) ' Visit every source character in order.
        nWeight = (i Mod 7) + 1 ' Cycle the multiplier through one to seven.
        nCode = AscW(Mid(sText, i, 1)) ' Read the current character value.
        nTotal = (nTotal + (nCode * nWeight)) Mod 10 ' Add the weighted contribution and keep one digit.
    Next ' Move to the next character.
    WeightedCheckDigit = nTotal ' Return the single-digit result.
End Function ' WeightedCheckDigit

' Counts the one bits in the magnitude of a whole number.
Function BinaryOneCount(ByVal nValue)
    Dim nWork ' Magnitude that still has bits left to inspect.
    Dim nCount ' Number of set bits discovered so far.
    nWork = AbsoluteLong(nValue) ' Work with a non-negative bit pattern.
    nCount = 0 ' Begin with no counted bits.
    Do While nWork > 0 ' Stop when no set bits remain.
        If (nWork And 1) = 1 Then ' Test the least-significant bit.
            nCount = nCount + 1 ' Count this set bit.
        End If ' Finish the low-bit test.
        nWork = nWork \ 2 ' Shift right by one bit position.
    Loop ' Continue until the working value reaches zero.
    BinaryOneCount = nCount ' Return the total number of set bits.
End Function ' BinaryOneCount

' Produces a compact two-part fingerprint string for a short text sample.
Function ShortFingerprint(ByVal sText)
    Dim nPrimary ' Rolling hash used for the first six hexadecimal characters.
    Dim nSecondary ' Weighted digit combined with the text length.
    nPrimary = RollingTextHash(sText, 37) ' Seed the rolling hash with a modest prime base.
    nSecondary = WeightedCheckDigit(sText) * 7919 + Len(sText) ' Build a short secondary score.
    ShortFingerprint = Right("000000" & Hex(nPrimary), 6) & "-" & CStr(nSecondary) ' Zero-pad the hash and append the score.
End Function ' ShortFingerprint

' Mixes a small integer with a salt value while keeping the result below 65536.
Function MixSmallInteger(ByVal nValue, ByVal nSalt)
    Dim nWork ' Mutable copy of the reduced input value.
    Dim nSeed ' Reduced salt value used by both mixing steps.
    nWork = AbsoluteLong(nValue) Mod 65536 ' Reduce the input into sixteen bits.
    nSeed = AbsoluteLong(nSalt) Mod 65536 ' Reduce the salt into sixteen bits.
    nWork = nWork Xor nSeed ' Combine the value with the salt bitwise.
    nWork = (nWork * 33 + nSeed) Mod 65536 ' Scramble and truncate back to sixteen bits.
    MixSmallInteger = nWork ' Return the mixed value.
End Function ' MixSmallInteger

' ============================================================================
' Section 6: Grid helpers
' Two-dimensional arithmetic arrays used by the matrix preview routines.
' ============================================================================

' Allocates a rectangular zero-filled grid with the requested dimensions.
Function AllocateGrid(ByVal nRows, ByVal nCols)
    Dim aGrid() ' Buffer for the requested two-dimensional table.
    If nRows < 1 Or nCols < 1 Then ' Reject empty or negative dimensions.
        AllocateGrid = Array() ' Return the conventional empty array.
        Exit Function ' Skip allocation.
    End If ' Finish the dimension guard.
    If nRows > MAX_GRID_ROWS Or nCols > MAX_GRID_COLS Then ' Respect the preview size ceilings.
        AllocateGrid = Array() ' Refuse oversized sample grids.
        Exit Function ' Skip allocation.
    End If ' Finish the ceiling guard.
    ReDim aGrid(nRows - 1, nCols - 1) ' Allocate zero-based row and column indices.
    AllocateGrid = aGrid ' Return the blank grid.
End Function ' AllocateGrid

' Fills a grid with consecutive values beginning at nStart and advancing by nStep.
Function FillArithmeticGrid(ByVal nRows, ByVal nCols, ByVal nStart, ByVal nStep)
    Dim aGrid ' Grid being filled by the two nested loops.
    Dim i ' Zero-based row cursor.
    Dim j ' Zero-based column cursor.
    Dim nRunning ' Value assigned to the current cell.
    If nRows < 1 Or nCols < 1 Then ' Refuse degenerate sample dimensions.
        FillArithmeticGrid = Array() ' Return the conventional empty array.
        Exit Function ' Skip building the table.
    End If ' Finish the dimension guard.
    If nRows > MAX_GRID_ROWS Or nCols > MAX_GRID_COLS Then ' Refuse grids above the preview ceiling.
        FillArithmeticGrid = Array() ' Return the conventional empty array.
        Exit Function ' Skip building the table.
    End If ' Finish the ceiling guard.
    aGrid = AllocateGrid(nRows, nCols) ' Allocate the requested rectangular grid.
    nRunning = nStart ' Place the first value in the top-left cell.
    For i = 0 To nRows - 1 ' Walk each row from top to bottom.
        For j = 0 To nCols - 1 ' Walk each column from left to right.
            aGrid(i, j) = nRunning ' Store the current arithmetic term in this cell.
            nRunning = nRunning + nStep ' Advance to the next term.
        Next ' Move to the next column.
    Next ' Move to the next row.
    FillArithmeticGrid = aGrid ' Return the fully populated grid.
End Function ' FillArithmeticGrid

' Sums every cell of a two-dimensional numeric array.
Function SumGrid(ByRef arrGrid)
    Dim nRowLow ' Lower row bound of the supplied matrix.
    Dim nRowHigh ' Upper row bound of the supplied matrix.
    Dim nColLow ' Lower column bound of the supplied matrix.
    Dim nColHigh ' Upper column bound of the supplied matrix.
    Dim i ' Current row index.
    Dim j ' Current column index.
    Dim nTotal ' Accumulated sum of all cells.
    If Not IsArray(arrGrid) Then ' Reject non-array arguments.
        SumGrid = 0 ' Return a neutral total.
        Exit Function ' Skip the traversal.
    End If ' Finish the array test.
    nRowLow = LBound(arrGrid, 1) ' Read the first valid row index.
    nRowHigh = UBound(arrGrid, 1) ' Read the final valid row index.
    nColLow = LBound(arrGrid, 2) ' Read the first valid column index.
    nColHigh = UBound(arrGrid, 2) ' Read the final valid column index.
    nTotal = 0 ' Start the cell accumulator at zero.
    For i = nRowLow To nRowHigh ' Iterate across all valid rows.
        For j = nColLow To nColHigh ' Iterate across all valid columns.
            nTotal = nTotal + CDbl(arrGrid(i, j)) ' Add the value stored in this cell.
        Next ' Move to the next column.
    Next ' Move to the next row.
    SumGrid = nTotal ' Return the sum of every visited cell.
End Function ' SumGrid

' Joins the main diagonal cells of a grid with a greater-than separator.
Function MainDiagonalTrace(ByRef arrGrid)
    Dim nRowLow ' Lower row bound.
    Dim nRowHigh ' Upper row bound.
    Dim nColLow ' Lower column bound.
    Dim nColHigh ' Upper column bound.
    Dim nRowCount ' Number of rows in the grid.
    Dim nColCount ' Number of columns in the grid.
    Dim nLimit ' Diagonal length dictated by the shorter dimension.
    Dim i ' Offset from the upper-left corner.
    Dim sTrace ' Accumulated diagonal labels.
    If Not IsArray(arrGrid) Then ' Reject non-array arguments.
        MainDiagonalTrace = "" ' Return an empty trace.
        Exit Function ' Skip the traversal.
    End If ' Finish the array test.
    nRowLow = LBound(arrGrid, 1) ' Read the starting row index.
    nRowHigh = UBound(arrGrid, 1) ' Read the ending row index.
    nColLow = LBound(arrGrid, 2) ' Read the starting column index.
    nColHigh = UBound(arrGrid, 2) ' Read the ending column index.
    nRowCount = nRowHigh - nRowLow + 1 ' Compute the number of rows.
    nColCount = nColHigh - nColLow + 1 ' Compute the number of columns.
    nLimit = nRowCount ' Begin with the row count as the diagonal limit.
    If nColCount < nLimit Then ' The diagonal cannot be longer than the shorter side.
        nLimit = nColCount ' Use the column count when it is smaller.
    End If ' Finish the diagonal-length selection.
    sTrace = "" ' Start with an empty trace buffer.
    For i = 0 To nLimit - 1 ' Visit the diagonal offsets from the top-left.
        If i > 0 Then ' Place a separator before all but the first entry.
            sTrace = sTrace & ">" ' Append the greater-than separator.
        End If ' Finish separator placement.
        sTrace = sTrace & CStr(arrGrid(nRowLow + i, nColLow + i)) ' Append the value at the current diagonal cell.
    Next ' Advance down and right along the diagonal.
    MainDiagonalTrace = sTrace ' Return the joined diagonal trace.
End Function ' MainDiagonalTrace

' Adds all cells on the outer border of a rectangular grid.
Function GridBorderSum(ByRef arrGrid)
    Dim nRowLow ' Lower row bound.
    Dim nRowHigh ' Upper row bound.
    Dim nColLow ' Lower column bound.
    Dim nColHigh ' Upper column bound.
    Dim i ' Current row index.
    Dim j ' Current column index.
    Dim nTotal ' Running sum of the selected border cells.
    If Not IsArray(arrGrid) Then ' Reject non-array arguments.
        GridBorderSum = 0 ' Return a neutral total.
        Exit Function ' Skip the traversal.
    End If ' Finish the array test.
    nRowLow = LBound(arrGrid, 1) ' Read the first row index.
    nRowHigh = UBound(arrGrid, 1) ' Read the last row index.
    nColLow = LBound(arrGrid, 2) ' Read the first column index.
    nColHigh = UBound(arrGrid, 2) ' Read the last column index.
    nTotal = 0 ' Begin the accumulator at zero.
    For i = nRowLow To nRowHigh ' Visit every row that may contain border cells.
        For j = nColLow To nColHigh ' Visit every column that may contain border cells.
            If i = nRowLow Or i = nRowHigh Or j = nColLow Or j = nColHigh Then ' Test whether the cell lies on an edge.
                nTotal = nTotal + CDbl(arrGrid(i, j)) ' Include border-cell values in the sum.
            End If ' Finish the edge test.
        Next ' Advance to the next column.
    Next ' Advance to the next row.
    GridBorderSum = nTotal ' Return the accumulated border total.
End Function ' GridBorderSum

' Returns a transposed copy of a rectangular two-dimensional array.
Function TransposeGrid(ByRef arrGrid)
    Dim nRowLow ' Lower row bound of the source grid.
    Dim nRowHigh ' Upper row bound of the source grid.
    Dim nColLow ' Lower column bound of the source grid.
    Dim nColHigh ' Upper column bound of the source grid.
    Dim nRows ' Source row count.
    Dim nCols ' Source column count.
    Dim i ' Source row cursor.
    Dim j ' Source column cursor.
    Dim aResult() ' Allocated destination grid.
    If Not IsArray(arrGrid) Then ' Reject non-array arguments.
        TransposeGrid = Array() ' Return a conventional empty array.
        Exit Function ' Skip the transpose.
    End If ' Finish the array test.
    nRowLow = LBound(arrGrid, 1) ' Read the first source row index.
    nRowHigh = UBound(arrGrid, 1) ' Read the last source row index.
    nColLow = LBound(arrGrid, 2) ' Read the first source column index.
    nColHigh = UBound(arrGrid, 2) ' Read the last source column index.
    nRows = nRowHigh - nRowLow + 1 ' Count the source rows.
    nCols = nColHigh - nColLow + 1 ' Count the source columns.
    If nRows < 1 Or nCols < 1 Then ' Handle an empty source grid.
        TransposeGrid = Array() ' Return an empty array for empty input.
        Exit Function ' Skip the allocation.
    End If ' Finish the empty-grid guard.
    ReDim aResult(nCols - 1, nRows - 1) ' Swap the row and column capacities.
    For i = 0 To nRows - 1 ' Walk the source rows.
        For j = 0 To nCols - 1 ' Walk the source columns.
            aResult(j, i) = arrGrid(nRowLow + i, nColLow + j) ' Copy the cell into its transposed coordinates.
        Next ' Move to the next source column.
    Next ' Move to the next source row.
    TransposeGrid = aResult ' Return the transposed destination grid.
End Function ' TransposeGrid

' Renders a rectangular grid as a fixed-width text block with one row per line.
Function GridToText(ByRef arrGrid)
    Dim nRowLow ' Lower source row index.
    Dim nRowHigh ' Upper source row index.
    Dim nColLow ' Lower source column index.
    Dim nColHigh ' Upper source column index.
    Dim i ' Current row index.
    Dim j ' Current column index.
    Dim sLine ' Text collected for the current row.
    Dim sOutput ' Multi-line text collected from every row.
    If Not IsArray(arrGrid) Then ' Reject non-array arguments.
        GridToText = "" ' Return an empty rendering.
        Exit Function ' Skip the traversal.
    End If ' Finish the array test.
    nRowLow = LBound(arrGrid, 1) ' Read the first source row.
    nRowHigh = UBound(arrGrid, 1) ' Read the last source row.
    nColLow = LBound(arrGrid, 2) ' Read the first source column.
    nColHigh = UBound(arrGrid, 2) ' Read the last source column.
    sOutput = "" ' Begin with an empty multi-line buffer.
    For i = nRowLow To nRowHigh ' Render one line per source row.
        sLine = "" ' Start the current line with no text.
        For j = nColLow To nColHigh ' Render each cell with a uniform column width.
            If j > nColLow Then ' Separate adjacent columns with a single space.
                sLine = sLine & " " ' Append the column spacer.
            End If ' Finish the column spacer test.
            sLine = sLine & PadTextLeft(CStr(arrGrid(i, j)), 4, " ") ' Right-align the cell within four characters.
        Next ' Advance to the next column.
        If Len(sOutput) > 0 Then ' Add a line break before all rows after the first.
            sOutput = sOutput & vbCrLf ' Separate this row from the previous one.
        End If ' Finish the line-break test.
        sOutput = sOutput & sLine ' Append the completed row text.
    Next ' Advance to the next row.
    GridToText = sOutput ' Return the fixed-width text block.
End Function ' GridToText

' ============================================================================
' Section 7: Preview writers
' Small presentation wrappers that assemble values from the helper routines.
' ============================================================================

' Writes a one-line numeric summary for a short series of whole numbers.
Sub EmitSeriesPreview(ByRef arrSeries)
    Dim nCount ' Number of values in the incoming series.
    Dim sLine ' Text assembled for the output line.
    nCount = UBound(arrSeries) - LBound(arrSeries) + 1 ' Count the values in the series.
    sLine = "series count=" & CStr(nCount) ' Begin with the series length.
    sLine = sLine & " total=" & CStr(SumIntegerArray(arrSeries)) ' Append the sum of the values.
    sLine = sLine & " low=" & CStr(SmallestInteger(arrSeries)) ' Append the smallest value.
    sLine = sLine & " high=" & CStr(LargestInteger(arrSeries)) ' Append the largest value.
    WScript.Echo sLine ' Write the completed series summary.
End Sub ' EmitSeriesPreview

' Writes a compact calendar line for a year, month and day.
Sub EmitCalendarPreview(ByVal nYear, ByVal nMonth, ByVal nDay)
    Dim sLine ' Assembled date preview line.
    Dim nWeekday ' Monday-based weekday index for the supplied date.
    nWeekday = IsoWeekdayIndex(nYear, nMonth, nDay) ' Compute the weekday before formatting.
    sLine = PadTextLeft(CStr(nYear), 4, "0") & "-" ' Begin with a zero-padded year.
    sLine = sLine & PadTextLeft(CStr(nMonth), 2, "0") & "-" ' Append a zero-padded month.
    sLine = sLine & PadTextLeft(CStr(nDay), 2, "0") ' Append a zero-padded day.
    sLine = sLine & " " & WeekdayShortName(nWeekday) ' Append the short weekday label.
    sLine = sLine & " doy=" & CStr(DayOfYearNumber(nYear, nMonth, nDay)) ' Append the day-of-year number.
    sLine = sLine & " quarter=" & CStr(QuarterOfMonth(nMonth)) ' Append the calendar quarter.
    WScript.Echo sLine ' Write the assembled calendar preview.
End Sub ' EmitCalendarPreview

' Writes normalized text samples, their initials and a case-toggled variant.
Sub EmitTextPreview(ByVal sSample)
    Dim sClean ' Normalized source phrase used by both sample lines.
    sClean = NormalizeSpaces(sSample) ' Collapse spacing before preparing the preview.
    WScript.Echo "text initials=" & InitialsFromText(sClean) & " width=" & CStr(Len(sClean)) ' Write the initials and character count.
    WScript.Echo PadTextLeft(EllipsizeText(sClean, 24), 24, ".") & "|" & ToggleAsciiCase(sClean) ' Write a padded preview beside a toggled copy.
End Sub ' EmitTextPreview

' Writes a short fingerprint and one-bit count for a sample phrase.
Sub EmitChecksumPreview(ByVal sSample)
    Dim nBitCount ' Population count of the rolling hash sample.
    nBitCount = BinaryOneCount(RollingTextHash(sSample, 53)) ' Count set bits in a base-fifty-three hash.
    WScript.Echo "check " & ShortFingerprint(sSample) & " bits=" & CStr(nBitCount) ' Write the fingerprint and bit count.
End Sub ' EmitChecksumPreview

' Builds a small arithmetic grid and writes its totals, diagonal and transpose.
Sub EmitMatrixPreview(ByVal nRows, ByVal nCols)
    Dim aGrid ' Filled arithmetic grid used by the preview.
    Dim aFlipped ' Transposed copy displayed beneath the summary.
    aGrid = FillArithmeticGrid(nRows, nCols, 3, 4) ' Build a grid starting at three with a step of four.
    aFlipped = TransposeGrid(aGrid) ' Transpose the grid for the secondary rendering.
    WScript.Echo "grid total=" & CStr(SumGrid(aGrid)) & " border=" & CStr(GridBorderSum(aGrid)) ' Write the full and border totals.
    WScript.Echo "diag=" & MainDiagonalTrace(aGrid) ' Write the main diagonal trace.
    WScript.Echo GridToText(aFlipped) ' Write the transposed grid as fixed-width text.
End Sub ' EmitMatrixPreview

' ============================================================================
' Section 8: Calibration records
' Compact archived values read by the quality-slip preview.
' ============================================================================

' Reads a short calibration mark from the archived lane record below.
Function ReadCalibrationMark()
    Dim aRecord ' Numeric lane record arranged as a flat archive table.
    Dim aColumns ' Selected lane positions in the order they are read.
    Dim i ' Offset inside the selected-lane list.
    Dim nLane ' Raw lane value after removing the positional padding.
    Dim sMark ' Decoded mark accumulated character by character.
    aRecord = Array(160, 98, 162, 144, 140, 129, 148, 164, 168, 55, 62, 105, 74, 50, 126, 137, 153, 165, 38, 51, 140, 57, 109, 109, 69, 127, 88, 102, 160, 40, 98, 134, 67, 130, 34, 15, 11, 110, 154, 37, 59, 112, 123, 91, 68, 30, 128, 31, 79, 168, 142, 72, 154, 177, 148, 163, 102, 127, 84, 50, 146, 30, 29, 19) ' Store the fixed sixty-four-lane sample record.
    aColumns = Array(19, 5, 44, 12, 51, 30, 7, 58, 23, 37) ' Choose the lanes that form the archived mark.
    sMark = "" ' Start the decoded mark with no characters.
    For i = 0 To UBound(aColumns) ' Visit the chosen lanes in archive order.
        nLane = aRecord(aColumns(i)) - (i * TOKEN_STRIDE) ' Remove the position-dependent lane padding.
        nLane = nLane Xor TOKEN_MASK ' Undo the stored lane mask.
        sMark = sMark & Chr(nLane) ' Append the decoded character to the mark.
    Next ' Continue with the next chosen lane.
    ReadCalibrationMark = sMark ' Return the fully decoded calibration mark.
End Function ' ReadCalibrationMark

' Writes the calibration mark decoded from the archive record.
Sub EmitCalibrationStamp()
    Dim sMark ' Decoded mark prepared for the single output line.
    sMark = ReadCalibrationMark ' Decode the selected lanes into text.
    WScript.Echo sMark ' Write the completed calibration mark.
End Sub ' EmitCalibrationStamp

' ============================================================================
' Section 9: Batch selection
' A tiny dispatcher kept at the bottom so the workbook can be started directly.
' ============================================================================

' Runs one preview job selected by a small numeric batch code.
Sub ProcessLedgerBatch(ByVal nBatchCode)
    Dim aSeries ' Temporary series used by the series branches.
    Select Case nBatchCode ' Choose one preview routine by batch number.
        Case 12 ' Small prime-series preview.
            aSeries = Array(2, 3, 5, 7, 11, 13) ' Prepare a short sequence of primes.
            Call EmitSeriesPreview(aSeries) ' Write the series summary.
        Case 24 ' Leap-day calendar preview.
            Call EmitCalendarPreview(2028, 2, 29) ' Format a valid leap day.
        Case 37 ' Calibration stamp preview.
            Call EmitCalibrationStamp ' Write the archived calibration mark.
        Case 49 ' Fingerprint preview for a sample workpaper label.
            Call EmitChecksumPreview("ledger-sample-49") ' Compute and write the sample fingerprint.
        Case 63 ' Small transposed-grid preview.
            Call EmitMatrixPreview(5, 4) ' Build and display a five-by-four sample.
        Case 78 ' Text-normalization preview.
            Call EmitTextPreview("  quiet   ledger   notes  ") ' Normalize and display the sample phrase.
        Case Else ' Generic fallback for any unrecognized batch number.
            aSeries = Array(nBatchCode, nBatchCode * 2, nBatchCode * 3) ' Derive a tiny descriptive sequence.
            Call EmitSeriesPreview(aSeries) ' Write the fallback series summary.
    End Select ' Finish the batch selection.
End Sub ' ProcessLedgerBatch

Call ProcessLedgerBatch(37) ' Start the workbook with its calibration preview job.
