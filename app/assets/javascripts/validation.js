// Client-side form validation.
//
// These methods are bound to the form submit buttons and return false if the form is invalid,
//   halting event propagation and preventing the form from being submitted.

function validateResourceFields(resourceName, parentId=null) {
    var isNewResource = !!document.getElementById('upload-panel');

    // Check new resource has at least a file/URL
    if (isNewResource && !validateUploadFormFields(resourceName, parentId)) {
        return false;
    }

    // Check the title is present, if the form has a title field that isn't marked as optional
    var title = $j('#' + resourceName + '_title');
    if (title.length && !title.val() && !title.data('optional')) {
        alert("Please specify the title!");
        title.focus();
        title.highlight();
        return false;
    }

    return true;
}

function validateUploadFormFields(resourceName=null, parentId=null) {
    if (parentId) {
        var files= $j(`#${parentId} input[type="file"][name="content_blobs[][data]"], input[type="hidden"][name="content_blobs[][data_url]"]`);
    }
    else {
        var files= $j('input[type="file"][name="content_blobs[][data]"], input[type="hidden"][name="content_blobs[][data_url]"]');
    }

    var hasFiles = files.toArray().some(function (f) { return f.value }); // Count non-blank file fields

    // Also count retained blobs from a previous upload attempt (shown after a validation error)
    if (!hasFiles) {
        const retainedSelector = 'input[name="retained_content_blob_ids[]"]';
        const retained = parentId ? $j(`#${parentId} ${retainedSelector}`) : $j(retainedSelector);
        hasFiles = retained.toArray().some(function (f) { return f.value; });
    }
    var valid = true;

    if ($j('#model_image_image_file').length) { // If it's a model...
        var hasImage = !!$j('#model_image_image_file').val();
        if (!hasFiles && !hasImage) {
            valid = false;
            alert("Please specify at least a file/image to upload or provide a URL.");
        }
    } else {
        if (!hasFiles && !$j('input[name="content_blobs[][data_url]"]').val()) {
            alert("Please specify a file to upload or provide a URL.");
            valid = false;
        }
    }

    if (!valid) {
        let uploadPanel = $j('#upload-panel');
        if (uploadPanel.length) {
            uploadPanel[0].scrollIntoView();
            uploadPanel.highlight();
        }
    }

    return valid;
}



function validateUploadNewVersion() {
    return validateUploadFormFields();
}

function createOrUpdateResource(resourceName) {
    // Disabling the button is handled automatically
    $j('form:has(#' + resourceName + '_submit_btn)').submit();
}
